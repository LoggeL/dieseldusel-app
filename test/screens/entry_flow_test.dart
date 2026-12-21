import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:dieseldusel/screens/scan.dart';
import 'package:dieseldusel/services/ai_scanner.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends FuelLogRepository {
  final written = <FuelLog>[];
  String? savedPhoto;

  @override
  Future<int> updateLog(FuelLog log) async {
    written.add(log);
    return 1;
  }

  @override
  Future<int> insertLog(FuelLog log, {String? sourceImagePath}) async {
    written.add(log);
    savedPhoto = sourceImagePath;
    return 1;
  }
}

class _Picker extends ImagePicker {
  int picked = 0;
  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    expect(requestFullMetadata, isFalse);
    return XFile('test-photo-${++picked}.jpg');
  }
}

class _Scanner extends AiScanner {
  _Scanner() : super(apiKey: 'mock');
  @override
  Future<Map<String, dynamic>> scanDashboard(File imageFile) async => {
    'total_km': '122.123',
    'trip_km': '543,2',
    'consumption': 7.25,
  };

  @override
  Future<Map<String, dynamic>> scanReceipt(File imageFile) async => {
    'date': '2025-01-03',
    'liters': 42.0618,
    'total_cost': 74.1,
  };
}

void main() {
  bool? saved;
  Future<void> start(
    WidgetTester tester,
    Widget screen, {
    double scale = 1,
  }) async {
    saved = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(builder: (_) => screen),
                );
                saved = result;
              },
              child: const Text('Öffnen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Öffnen'));
    await tester.pumpAndSettle();
  }

  testWidgets('open settings closes scan without reporting a saved entry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var opened = 0;
    await start(tester, ScanScreen(onOpenSettings: () => opened++));
    expect(find.text('Manuell erfassen'), findsOneWidget);
    await tester.tap(find.text('Einstellungen öffnen'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byType(ScanScreen), findsNothing);
    expect(saved, isNull);
  });

  testWidgets('a keyless scan offers immediate manual entry at 200% text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await start(tester, const ScanScreen(), scale: 2);
    expect(find.text('Fotoscan einrichten'), findsOneWidget);
    await tester.ensureVisible(find.text('Manuell erfassen'));
    await tester.tap(find.text('Manuell erfassen'));
    await tester.pumpAndSettle();
    expect(find.text('Tankstopp erfassen'), findsOneWidget);
    expect(find.text('Noch offen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'correcting a note keeps every original reading and the stored zero',
    (tester) async {
      final original = FuelLog(
        id: 4,
        date: '2021-08-03',
        totalKm: 100000,
        tripKm: 555.298,
        liters: 42.05672,
        costs: 84.92,
        euroPerLiter: 0,
        note: 'Alt',
        createdAt: '2021-08-03 14:31:00',
      );
      final repository = _Repository();
      await start(
        tester,
        ManualEntryScreen(existingLog: original, repository: repository),
      );
      expect(find.text('42,05672'), findsOneWidget);
      expect(find.text('Literpreis berechnen'), findsOneWidget);
      final note = find.byType(TextFormField).last;
      await tester.ensureVisible(note);
      await tester.enterText(note, 'Neu');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Änderungen speichern'));
      await tester.pumpAndSettle();
      expect(repository.written.single.toBackupMap(), {
        ...original.toBackupMap(),
        'note': 'Neu',
      });
      expect(saved, isTrue);
    },
  );

  testWidgets(
    'manual save validates required fields and accepts two receipt values',
    (tester) async {
      final repository = _Repository();
      await start(tester, ManualEntryScreen(repository: repository));
      await tester.tap(find.text('Tankstopp speichern'));
      await tester.pumpAndSettle();
      expect(find.text('Bitte ausfüllen'), findsNWidgets(5));
      expect(repository.written, isEmpty);
      for (final (index, value) in [
        '192.123',
        '500,2',
        '46,0075',
        '83,73',
      ].indexed) {
        final field = find.byType(TextFormField).at(index);
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
        await tester.pumpAndSettle();
      }
      expect(find.text('Literpreis automatisch berechnet'), findsOneWidget);
      expect(find.text('Bitte ausfüllen'), findsNothing);
      await tester.tap(find.text('Tankstopp speichern'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(repository.written.single.liters, 46.0075);
      expect(repository.written.single.euroPerLiter, 1.82);
    },
  );

  testWidgets('one photo can be completed manually without a second upload', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final picker = _Picker();
    final repository = _Repository();
    await start(
      tester,
      ScanScreen(scanner: _Scanner(), picker: picker, repository: repository),
    );
    await tester.tap(find.text('Cockpit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kamera öffnen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ohne zweites Foto weiter'));
    await tester.pumpAndSettle();
    expect(find.text('122123'), findsOneWidget);
    expect(find.text('543,2'), findsOneWidget);
    expect(find.textContaining('heute voreingestellt'), findsOneWidget);
    expect(picker.picked, 1);
    expect(repository.written, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Zweites Foto ergänzen?'), findsOneWidget);
  });

  for (final save in [false, true]) {
    testWidgets(
      'review before writing, return success and respect photo setting ($save)',
      (tester) async {
        SharedPreferences.setMockInitialValues({'save_scan_images': save});
        final repository = _Repository();
        await start(
          tester,
          ScanScreen(
            scanner: _Scanner(),
            picker: _Picker(),
            repository: repository,
          ),
        );

        for (final label in ['Tankbeleg', 'Cockpit']) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Aus Galerie wählen'));
          await tester.pumpAndSettle();
        }
        expect(repository.written, isEmpty);
        expect(find.text('Scan prüfen'), findsOneWidget);
        expect(find.text('Literpreis automatisch berechnet'), findsOneWidget);
        await tester.tap(find.text('Tankstopp speichern'));
        await tester.pumpAndSettle();
        final log = repository.written.single;
        expect(log.date, '2025-01-03');
        expect(log.totalKm, 122123);
        expect(log.tripKm, 543.2);
        expect(log.liters, 42.0618);
        expect(log.euroPerLiter, 1.762);
        expect(repository.savedPhoto, save ? 'test-photo-1.jpg' : isNull);
        expect(find.text('Öffnen'), findsOneWidget);
        expect(find.byType(ScanScreen), findsNothing);
        expect(saved, isTrue);
      },
    );
  }
}
