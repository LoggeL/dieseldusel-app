import 'dart:async';
import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/widgets/photo_viewer.dart';
import 'package:dieseldusel/widgets/saved_celebration.dart';
import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:dieseldusel/screens/scan.dart';
import 'package:dieseldusel/services/ai_scanner.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Storage extends ImageStorageService {
  _Storage(this.saved) : super.forDirectory(Directory.systemTemp);
  final List<ScanPhoto> saved;
  @override
  Future<List<ScanPhoto>> getImages(int entryId) async => saved;
}

class _Repository extends FuelLogRepository {
  _Repository([List<ScanPhoto> stored = const []])
    : super(imageStorageService: _Storage(stored));
  final written = <FuelLog>[];
  final newPhotos = <PhotoKind, String>{};

  @override
  Future<int> updateWithPhotos(FuelLog log, List<ScanPhoto> photos) async {
    expect(log.id, isNotNull);
    return _save(log, photos);
  }

  @override
  Future<int> insertWithPhotos(FuelLog log, List<ScanPhoto> photos) async {
    expect(log.id, isNull);
    return _save(log, photos);
  }

  int _save(FuelLog log, List<ScanPhoto> photos) {
    written.add(log);
    for (final photo in photos) {
      newPhotos[photo.kind] = photo.path;
    }
    return 1;
  }
}

class _FullDisk extends _Repository {
  @override
  Future<int> insertWithPhotos(FuelLog log, List<ScanPhoto> photos) async =>
      throw const FileSystemException('full');
}

final _book = Logbook([
  for (var i = 0; i < 6; i++)
    FuelLog(
      id: 10 - i,
      date: '2025-0${7 - i}-04',
      totalKm: 192123 - i * 800,
      tripKm: 800,
      liters: 56,
      costs: 95.2,
      euroPerLiter: 1.7,
    ),
]);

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

class _DelayedScanner extends _Scanner {
  final answer = Completer<Map<String, dynamic>>();
  @override
  Future<Map<String, dynamic>> scanDashboard(File imageFile) => answer.future;
}

class _OfflineScanner extends _Scanner {
  @override
  Future<Map<String, dynamic>> scanDashboard(File imageFile) async =>
      throw const HttpException('Offline');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  bool? saved;
  Future<void> start(
    WidgetTester tester,
    Widget screen, {
    double scale = 1,
    bool still = false,
  }) async {
    saved = null;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: still,
          ),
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

  testWidgets('setup reloads scan access without losing the open form', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var opened = 0;
    await start(
      tester,
      ScanScreen(
        onOpenSettings: () async {
          opened++;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('openrouter_api_key', 'mock');
        },
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, '90000');
    await tester.pumpAndSettle();
    expect(find.text('Cockpit'), findsOneWidget);
    await tester.tap(find.text('Einstellungen öffnen'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.byType(ScanScreen), findsOneWidget);
    expect(find.text('Einstellungen öffnen'), findsNothing);
    expect(find.text('90000'), findsOneWidget);
    await tester.tap(find.text('Cockpit'));
    await tester.pumpAndSettle();
    expect(find.text('Werte auslesen'), findsOneWidget);
    expect(saved, isNull);
  });

  testWidgets('a keyless scan offers immediate manual entry at 200% text', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await start(tester, const ScanScreen(), scale: 2);
    expect(find.text('Beleg'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(5));
    expect(find.text('Noch offen'), findsOneWidget);
    // On-board computer and note wait behind one tap.
    await tester.ensureVisible(find.textContaining('Mehr angeben'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Mehr angeben'));
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNWidgets(7));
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

  Future<void> add(
    WidgetTester tester,
    String label, {
    bool camera = false,
  }) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(camera ? 'Kamera öffnen' : 'Aus Galerie wählen'),
    );
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, List<String> numbers) async {
    for (final (index, value) in numbers.indexed) {
      final field = find.byType(TextFormField).at(index);
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      await tester.pumpAndSettle();
    }
  }

  testWidgets('a photo by itself protects the draft before any text is typed', (
    tester,
  ) async {
    final repository = _Repository();
    await start(
      tester,
      ScanScreen(
        picker: _Picker(),
        repository: repository,
        onOpenSettings: () =>
            fail('A pending camera image must not close the form'),
      ),
    );
    await add(tester, 'Beleg');
    expect(find.text('Einstellungen öffnen'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Weiter bearbeiten'));
    await tester.pumpAndSettle();
    expect(find.byType(PhotoThumbnail), findsOneWidget);
    expect(repository.written, isEmpty);
    await tester.tap(find.byTooltip('Beleg aus Entwurf entfernen'));
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen öffnen'), findsOneWidget);
    expect(find.byType(PhotoThumbnail), findsNothing);
  });

  testWidgets(
    'camera and gallery work locally without a key and default to keeping both',
    (tester) async {
      final repository = _Repository();
      await start(
        tester,
        ScanScreen(picker: _Picker(), repository: repository),
      );
      await add(tester, 'Cockpit', camera: true);
      await add(tester, 'Beleg');
      expect(find.byType(PhotoThumbnail), findsNWidgets(2));
      expect(repository.written, isEmpty);
      await enter(tester, ['121000', '502,1', '40,01', '71,92']);
      await tester.tap(find.text('Tankstopp speichern'));
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(repository.newPhotos, {
        PhotoKind.dashboard: 'test-photo-1.jpg',
        PhotoKind.receipt: 'test-photo-2.jpg',
      });
    },
  );

  testWidgets('failed scan keeps a photo and leaves manual entry available', (
    tester,
  ) async {
    final repository = _Repository();
    await start(
      tester,
      ScanScreen(
        scanner: _OfflineScanner(),
        picker: _Picker(),
        repository: repository,
      ),
    );
    await add(tester, 'Cockpit');
    expect(find.textContaining('Offline'), findsOneWidget);
    expect(find.byType(PhotoThumbnail), findsOneWidget);
    await enter(tester, ['121000', '502,1', '40,01', '71,92']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(repository.newPhotos, {PhotoKind.dashboard: 'test-photo-1.jpg'});
  });

  testWidgets('cancelling never persists images or data', (tester) async {
    final repository = _Repository();
    await start(
      tester,
      ScanScreen(
        scanner: _Scanner(),
        picker: _Picker(),
        repository: repository,
      ),
    );
    await add(tester, 'Cockpit', camera: true);
    expect(find.text('122123'), findsOneWidget);
    expect(find.text('543,2'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Verwerfen'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanScreen), findsNothing);
    expect(repository.written, isEmpty);
    expect(repository.newPhotos, isEmpty);
    expect(saved, isNull);
  });

  testWidgets('editing adds only the missing photo and retains saved data', (
    tester,
  ) async {
    final original = FuelLog(
      id: 4,
      date: '2021-08-03',
      totalKm: 100000,
      tripKm: 555.298,
      liters: 42.05672,
      costs: 84.92,
      euroPerLiter: 0,
      note: 'Alt',
    );
    final repository = _Repository([
      const ScanPhoto(PhotoKind.dashboard, 'existing.jpg'),
    ]);
    await start(
      tester,
      ManualEntryScreen(
        existingLog: original,
        repository: repository,
        picker: _Picker(),
        scanner: _Scanner(),
      ),
    );
    expect(find.byTooltip('Cockpit aus Entwurf entfernen'), findsNothing);
    await add(tester, 'Beleg');
    expect(find.byType(PhotoThumbnail), findsNWidgets(2));
    await tester.tap(find.text('Änderungen speichern'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(repository.written.single.toBackupMap(), original.toBackupMap());
    expect(repository.newPhotos, {PhotoKind.receipt: 'test-photo-1.jpg'});
  });

  Future<void> startDelayedScan(
    WidgetTester tester,
    _DelayedScanner scanner,
    _Repository repository,
  ) async {
    await start(
      tester,
      ScanScreen(scanner: scanner, picker: _Picker(), repository: repository),
    );
    await tester.tap(find.text('Cockpit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kamera öffnen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Cockpit wird gelesen …'), findsOneWidget);
  }

  testWidgets(
    'a second capture and manual corrections can finish before the first reply',
    (tester) async {
      final scanner = _DelayedScanner();
      final repository = _Repository();
      await startDelayedScan(tester, scanner, repository);
      await tester.tap(find.text('Beleg'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.tap(find.text('Aus Galerie wählen'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(PhotoThumbnail), findsNWidgets(2));
      expect(find.text('42,0618'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '90000');
      await tester.pump();
      scanner.answer.complete({'total_km': 111111, 'trip_km': '512,6'});
      await tester.pumpAndSettle();
      expect(find.text('512,6'), findsOneWidget);
      expect(find.text('90000'), findsOneWidget);
      await tester.tap(find.text('Tankstopp speichern'));
      await tester.pumpAndSettle();
      expect(repository.written.single.totalKm, 90000);
      expect(repository.newPhotos, {
        PhotoKind.dashboard: 'test-photo-1.jpg',
        PhotoKind.receipt: 'test-photo-2.jpg',
      });
    },
  );

  testWidgets('a late response is ignored once the user elects manual input', (
    tester,
  ) async {
    final scanner = _DelayedScanner();
    final repository = _Repository();
    await startDelayedScan(tester, scanner, repository);
    await tester.tap(find.text('Selbst eintragen'));
    await tester.pumpAndSettle();
    scanner.answer.complete({'total_km': 333333, 'trip_km': 666});
    await tester.pumpAndSettle();
    expect(find.text('333333'), findsNothing);
    expect(find.byType(PhotoThumbnail), findsOneWidget);
    await enter(tester, ['90000', '543,2', '50', '91']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(repository.newPhotos, {PhotoKind.dashboard: 'test-photo-1.jpg'});
  });

  for (final save in [false, true]) {
    testWidgets('two scans, receipt first, respect preference ($save)', (
      tester,
    ) async {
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
      await add(tester, 'Beleg');
      await add(tester, 'Cockpit');
      expect(repository.written, isEmpty);
      expect(find.text('Literpreis automatisch berechnet'), findsOneWidget);
      await tester.tap(find.text('Tankstopp speichern'));
      await tester.pumpAndSettle();
      final log = repository.written.single;
      expect(log.date, '2025-01-03');
      expect(log.totalKm, 122123);
      expect(log.tripKm, 543.2);
      expect(log.liters, 42.0618);
      expect(log.euroPerLiter, 1.762);
      expect(
        repository.newPhotos,
        save
            ? {
                PhotoKind.receipt: 'test-photo-1.jpg',
                PhotoKind.dashboard: 'test-photo-2.jpg',
              }
            : isEmpty,
      );
      expect(saved, isTrue);
    });
  }

  testWidgets('per-entry opt-out keeps preferences unchanged', (tester) async {
    final repository = _Repository();
    await start(
      tester,
      ScanScreen(
        scanner: _Scanner(),
        picker: _Picker(),
        repository: repository,
      ),
    );
    await add(tester, 'Beleg');
    await add(tester, 'Cockpit');
    await tester.tap(find.text('Neue Fotos lokal behalten'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nur zur Ansicht'), findsOneWidget);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(repository.newPhotos, isEmpty);
    expect(
      (await SharedPreferences.getInstance()).getBool('save_scan_images'),
      isNull,
    );
  });

  String typed(WidgetTester tester, int index) => tester
      .widget<TextFormField>(find.byType(TextFormField).at(index))
      .controller!
      .text;

  testWidgets('the missing half of the trip is offered, never forced', (
    tester,
  ) async {
    await start(tester, ScanScreen(book: _book));
    expect(find.textContaining('Zuletzt 192.123 km'), findsOneWidget);
    await enter(tester, ['192959']);
    expect(typed(tester, 1), isEmpty);
    await tester.tap(find.text('836 km seit letztem Stopp übernehmen'));
    await tester.pumpAndSettle();
    expect(typed(tester, 1), '836');
    expect(find.textContaining('übernehmen'), findsNothing);

    await enter(tester, ['']);
    await tester.tap(find.text('Kilometerstand 192.959 übernehmen'));
    await tester.pumpAndSettle();
    expect(typed(tester, 0), '192959');
    await enter(tester, ['192960']);
    expect(typed(tester, 1), '836');
  });

  testWidgets('doubts stay hints: an unusual entry can still be saved', (
    tester,
  ) async {
    final repository = _Repository();
    await start(tester, ScanScreen(book: _book, repository: repository));
    await enter(tester, ['100000', '90', '48,5', '20', '1,7']);
    // Leaving the last field reveals the hints.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('standen schon 192.123 km'), findsOneWidget);
    expect(find.textContaining('ungewöhnlich viel'), findsOneWidget);
    expect(find.textContaining('Stimmt der Betrag?'), findsOneWidget);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(repository.written.single.totalKm, 100000);
  });

  testWidgets('next skips the calculated price and puts the keyboard away', (
    tester,
  ) async {
    await start(tester, const ScanScreen());
    await tester.tap(find.byType(TextFormField).first);
    await tester.pumpAndSettle();
    for (final value in ['192959', '836', '48,5', '82,45']) {
      tester.testTextInput.enterText(value);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
    }
    expect(
      [for (var i = 0; i < 5; i++) typed(tester, i)],
      ['192959', '836', '48,5', '82,45', '1,7'],
    );
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('an open keyboard leaves the field and saving in view', (
    tester,
  ) async {
    await start(tester, ScanScreen(book: _book));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    for (var i = 0; i < 5; i++) {
      final field = find.byType(TextFormField).at(i);
      await tester.showKeyboard(field);
      await tester.pumpAndSettle();
      final save = tester.getRect(find.byType(FilledButton));
      expect(save.bottom, lessThanOrEqualTo(800 - 320));
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(save.top));
      expect(tester.getRect(field).top, greaterThanOrEqualTo(64));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a hidden invalid reading opens its section on save', (
    tester,
  ) async {
    final repository = _Repository();
    await start(tester, ManualEntryScreen(repository: repository));
    await enter(tester, ['192959', '836', '48,5', '82,45']);
    Future<void> toggle() async {
      await tester.ensureVisible(find.textContaining('Mehr angeben'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Mehr angeben'));
      await tester.pumpAndSettle();
    }

    await toggle();
    await tester.enterText(find.byType(TextFormField).at(5), '0');
    await toggle();
    expect(find.byType(TextFormField), findsNWidgets(5));
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Größer als 0'), findsOneWidget);
    expect(repository.written, isEmpty);
    expect(saved, isNull);
  });

  testWidgets('a scanned computer reading is shown right away', (tester) async {
    await start(
      tester,
      ScanScreen(
        scanner: _Scanner(),
        picker: _Picker(),
        repository: _Repository(),
      ),
    );
    await add(tester, 'Cockpit');
    expect(find.text('7,25'), findsOneWidget);
  });

  testWidgets('the celebration follows the write, and a tap skips it', (
    tester,
  ) async {
    final repository = _Repository();
    await start(tester, ScanScreen(book: _book, repository: repository));
    await enter(tester, ['192923', '800', '48', '81,60']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(repository.written, hasLength(1));
    expect(find.text('1,0 unter deinem Schnitt'), findsWidgets);
    expect(find.text('Sparsamste Fahrt bisher'), findsOneWidget);
    expect(saved, isNull);
    await tester.tap(find.byType(SavedCelebration));
    await tester.pump();
    expect(saved, isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(ScanScreen), findsNothing);
    expect(find.text('Öffnen'), findsOneWidget);
  });

  testWidgets('system back during the celebration still reports the save', (
    tester,
  ) async {
    await start(tester, ScanScreen(repository: _Repository()));
    await enter(tester, ['192923', '800', '48', '81,60']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(find.text('Öffnen'), findsOneWidget);
  });

  testWidgets('reduced motion shows a still confirmation and returns', (
    tester,
  ) async {
    await start(
      tester,
      ScanScreen(book: _book, repository: _Repository()),
      still: true,
    );
    await enter(tester, ['192923', '800', '64', '108,80']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('8,0'), findsWidgets);
    expect(find.text('Durstigste Fahrt bisher'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(saved, isTrue);
  });

  testWidgets('a failed write stays in the form without a celebration', (
    tester,
  ) async {
    await start(tester, ScanScreen(repository: _FullDisk()));
    await enter(tester, ['192923', '800', '48', '81,60']);
    await tester.tap(find.text('Tankstopp speichern'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SavedCelebration), findsNothing);
    expect(find.textContaining('Speichern fehlgeschlagen'), findsOneWidget);
    expect(typed(tester, 0), '192923');
    expect(saved, isNull);
    await tester.pumpAndSettle();
  });
}
