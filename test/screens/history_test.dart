import 'dart:async';
import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/screens/entry_detail.dart';
import 'package:dieseldusel/screens/history.dart';
import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/liquid.dart';
import 'package:dieseldusel/widgets/log_tile.dart';
import 'package:dieseldusel/widgets/photo_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoImages extends ImageStorageService {
  _NoImages() : super.forDirectory(Directory.systemTemp);

  @override
  Future<List<ScanPhoto>> getImages(int entryId) async => const [];
}

class _Repository extends FuelLogRepository {
  _Repository({this.fails = false}) : super(imageStorageService: _NoImages());

  final bool fails;
  final deleted = <int>[];

  @override
  Future<int> deleteLog(int id) async {
    if (fails) throw StateError('locked');
    deleted.add(id);
    return 1;
  }
}

FuelLog _sample(int month, {int? id, bool missing = false}) {
  return FuelLog(
    id: id,
    date: '2025-${month.toString().padLeft(2, '0')}-10',
    totalKm: 100000 + 500 * month,
    tripKm: 500,
    liters: missing ? 0 : 35,
    costs: missing ? 0 : 70,
    euroPerLiter: 0,
    consumptionBordcomputer: 6.8,
    note: 'Stopp $month',
  );
}

Future<void> _show(
  WidgetTester tester,
  Widget screen, {
  double scale = 1,
  ThemeData? theme,
  bool reduceMotion = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(scale == 1 ? 360 : 320, 780);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.dark,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      home: screen,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Large type pushes the only match below the filters.
Future<void> _showRow(WidgetTester tester) async {
  final row = find.byType(LogTile, skipOffstage: false);
  expect(row, findsOneWidget);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
}

/// The row keeps its state behind an opened container.
Finder get _detail => find.byType(EntryDetailScreen).hitTestable();

void main() {
  final book = Logbook([
    for (var month = 12; month > 0; month--)
      _sample(month, missing: month == 1),
  ]);

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'history finds German dates and isolates incomplete rows at $scale×',
      (tester) async {
        await _show(
          tester,
          HistoryScreen(book: book, onRefresh: () async {}),
          scale: scale,
        );
        expect(find.byTooltip('Eintrag hinzufügen'), findsNothing);
        final field = find.byType(TextField);
        for (final query in [
          '10.12.2025',
          '106.000',
          'stopp 12',
          '10. Dezember',
        ]) {
          await tester.enterText(field, query);
          await tester.pumpAndSettle();
          await _showRow(tester);
          expect(find.byType(LogTile), findsOneWidget);
          expect(find.text('Stopp 12'), findsOneWidget);
          expect(find.text('Dezember 2025'), findsOneWidget);
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, 1200),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Suche löschen'));
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Ohne Statistik (1)'));
        await _showRow(tester);
        expect(find.byType(LogTile), findsOneWidget);
        expect(find.text('Stopp 1'), findsOneWidget);
        expect(find.text('Menge fehlt'), findsOneWidget);
        expect(find.text('Kosten fehlen'), findsOneWidget);
        expect(find.text('Ohne Statistik'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('detail, zoom and edit preserve the selected stop at $scale×', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final log = _sample(3, id: 17);
      final values = Logbook(
        [log],
        photos: const {
          17: [
            ScanPhoto(PhotoKind.dashboard, 'test/fixtures/dashboard.jpg'),
            ScanPhoto(PhotoKind.receipt, 'test/fixtures/receipt.jpg'),
          ],
        },
      );
      final repository = _Repository();
      var reads = 0;
      await _show(
        tester,
        HistoryScreen(
          book: values,
          repository: repository,
          onRefresh: () async {
            reads++;
          },
        ),
        scale: scale,
      );
      await _tap(tester, find.text('Stopp 3'));
      expect(_detail, findsOneWidget);
      final photos = find.descendant(
        of: find.byType(EntryDetailScreen),
        matching: find.byType(PhotoThumbnail),
      );
      expect(photos, findsNWidgets(2));
      await _tap(tester, photos.last);
      expect(
        find.descendant(
          of: find.byType(FittedBox),
          matching: find.text('Beleg'),
        ),
        findsOneWidget,
      );
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Vergrößern'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Zoom zurücksetzen'), findsOneWidget);
      await tester.tap(find.byTooltip('Vorheriges Foto'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(FittedBox),
          matching: find.text('Cockpit'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Vergrößern'), findsOneWidget);
      await tester.tap(find.byTooltip('Schließen'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      await tester.tap(find.byTooltip('Bearbeiten'));
      await tester.pumpAndSettle();
      final editor = tester.widget<ManualEntryScreen>(
        find.byType(ManualEntryScreen),
      );
      expect(editor.existingLog, same(log));
      expect(editor.repository, same(repository));
      expect(reads, 0);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('paging keeps actions on the visible stop, $name $scale×', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final logs = [
          _sample(3, id: 3).copyWith(liters: 40),
          _sample(2, id: 2).copyWith(liters: 30),
          _sample(1, id: 1, missing: true),
        ];
        await _show(
          tester,
          HistoryScreen(
            book: Logbook(logs),
            repository: _Repository(),
            onRefresh: () async {},
          ),
          scale: scale,
          theme: theme,
        );
        await _tap(tester, find.text('Stopp 3'));
        expect(find.text('Montag, 10. März 2025'), findsOneWidget);
        // 70 L on 1000 km: this stop used 8, the average is 7.
        expect(find.text('1,0 über deinem Schnitt'), findsOneWidget);
        expect(find.text('Bordcomputer zeigte 1,2 weniger: 6,8'), findsOne);
        expect(find.byTooltip('Nächster Stopp'), findsNothing);
        final fullest = tester
            .widget<LiquidTank>(find.byType(LiquidTank))
            .level;

        await tester.tap(find.byTooltip('Voriger Stopp'));
        await tester.pumpAndSettle();
        expect(find.text('Montag, 10. Februar 2025'), findsOneWidget);
        expect(find.text('1,0 unter deinem Schnitt'), findsOneWidget);
        expect(
          tester.widget<LiquidTank>(find.byType(LiquidTank)).level / fullest,
          closeTo(0.75, 0.001),
        );

        await tester.drag(find.byType(PageView), const Offset(300, 0));
        await tester.pumpAndSettle();
        expect(find.text('Freitag, 10. Januar 2025'), findsOneWidget);
        expect(find.text('Menge fehlt').hitTestable(), findsOneWidget);
        expect(find.byTooltip('Voriger Stopp'), findsNothing);

        await tester.tap(find.byTooltip('Bearbeiten'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<ManualEntryScreen>(find.byType(ManualEntryScreen))
              .existingLog,
          same(logs.last),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('months add up and their heading stays while scrolling', (
    tester,
  ) async {
    final values = Logbook([
      for (var day = 20; day > 0; day--)
        _sample(12, id: 100 + day).copyWith(
          date: '2025-12-${day.toString().padLeft(2, '0')}',
          note: 'Tag $day',
        ),
      _sample(11, id: 2),
    ]);
    await _show(tester, HistoryScreen(book: values, onRefresh: () async {}));
    expect(find.text('Dezember 2025'), findsOneWidget);
    expect(find.text('1.400,00 €  ·  10.000 km'), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Tag 20'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Dezember 2025').hitTestable()).dy,
      lessThan(40),
    );

    await tester.scrollUntilVisible(
      find.text('Stopp 11'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('November 2025'), findsOneWidget);
    expect(find.text('70,00 €  ·  500 km'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a book of many years only builds what is on screen', (
    tester,
  ) async {
    final values = Logbook([
      for (var year = 2025; year > 2000; year--)
        for (var month = 12; month > 0; month--)
          _sample(month, id: year * 100 + month).copyWith(
            date: '$year-${month.toString().padLeft(2, '0')}-10',
            note: 'Stopp $month/$year',
          ),
    ]);
    await _show(tester, HistoryScreen(book: values, onRefresh: () async {}));
    expect(
      find.byType(LogTile, skipOffstage: false).evaluate().length,
      lessThan(15),
    );
    await tester.scrollUntilVisible(
      find.text('Stopp 1/2001'),
      900,
      maxScrolls: 100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Januar 2001'), findsOneWidget);
  });

  testWidgets('year and photo filters combine and retain the correct id', (
    tester,
  ) async {
    final values = Logbook(
      [
        _sample(3, id: 8),
        _sample(2, id: 7).copyWith(date: '2024-02-20'),
        _sample(1, id: 6).copyWith(date: '2024-01-20'),
      ],
      photos: const {
        8: [ScanPhoto(PhotoKind.dashboard, 'test/fixtures/dashboard.jpg')],
        7: [ScanPhoto(PhotoKind.legacy, 'test/fixtures/receipt.jpg')],
      },
    );
    await _show(tester, HistoryScreen(book: values, onRefresh: () async {}));
    expect(find.text('Treffer'), findsNothing);
    await _tap(tester, find.text('2024'));
    expect(find.byType(LogTile), findsNWidgets(2));
    expect(find.text('Treffer'), findsOneWidget);
    expect(find.text('140,00'), findsOneWidget);
    expect(find.text('1.000'), findsOneWidget);
    await _tap(tester, find.text('Alle'));
    expect(find.byType(LogTile), findsNWidgets(3));
    expect(find.text('Treffer'), findsNothing);
    await _tap(tester, find.text('Mit Fotos (2)'));
    expect(find.byType(LogTile), findsNWidgets(2));
    await _tap(tester, find.text('2024'));
    final selected = tester.widget<LogTile>(find.byType(LogTile));
    expect(selected.log.id, 7);
    expect(selected.photos.single.kind, PhotoKind.legacy);
    await tester.tap(find.byType(PhotoThumbnail));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.byTooltip('Nächstes Foto'), findsNothing);
  });

  testWidgets('pulling a photo down closes it, a short pull does not', (
    tester,
  ) async {
    await _show(
      tester,
      EntryDetailScreen(
        log: _sample(3, id: 8),
        photos: const [
          ScanPhoto(PhotoKind.receipt, 'test/fixtures/receipt.jpg'),
        ],
      ),
    );
    await _tap(tester, find.byType(PhotoThumbnail));
    await tester.timedDragFrom(
      const Offset(180, 300),
      const Offset(0, 60),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.timedDragFrom(
      const Offset(180, 300),
      const Offset(0, 220),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(_detail, findsOneWidget);
  });

  test('one canister on top does not make every tank look half empty', () {
    FuelLog fill(double liters) => FuelLog(
      date: '2026-01-01',
      totalKm: 1000,
      tripKm: 500,
      liters: liters,
      costs: 80,
      euroPerLiter: 1.6,
    );
    expect(tankSizeOf([]), defaultTankSize);
    expect(tankSizeOf([fill(40), fill(62)]), 62);
    expect(tankSizeOf([for (var i = 0; i < 30; i++) fill(60), fill(112)]), 60);
  });

  testWidgets('a stop without its book uses a fixed scale and no neighbours', (
    tester,
  ) async {
    await _show(
      tester,
      EntryDetailScreen(
        log: _sample(3, id: 8).copyWith(liters: 40),
        photos: const [],
        photoError: true,
      ),
      reduceMotion: true,
    );
    expect(
      tester.widget<LiquidTank>(find.byType(LiquidTank)).level,
      closeTo(0.45, 0.001),
    );
    expect(find.text('40,00'), findsOneWidget);
    expect(find.text('8,00'), findsOneWidget);
    expect(find.textContaining('deinem Schnitt'), findsNothing);
    expect(find.text('Literpreis fehlt'), findsOneWidget);
    expect(find.text('Fotos nicht verfügbar'), findsOneWidget);
    expect(find.byTooltip('Voriger Stopp'), findsNothing);
    expect(find.byTooltip('Nächster Stopp'), findsNothing);
  });

  testWidgets('cancel keeps both rows, delete waits for a new snapshot', (
    tester,
  ) async {
    final repository = _Repository();
    final pending = Completer<void>();
    final initial = Logbook([_sample(1, id: 8), _sample(1, id: 7)]);
    final current = ValueNotifier(initial);
    addTearDown(current.dispose);
    var refreshes = 0;
    await _show(
      tester,
      ValueListenableBuilder<Logbook>(
        valueListenable: current,
        builder: (context, book, _) => HistoryScreen(
          book: book,
          repository: repository,
          onRefresh: () async {
            refreshes++;
            await pending.future;
            current.value = Logbook([initial.logs.last]);
          },
        ),
      ),
    );

    for (final action in ['Behalten', 'Löschen']) {
      await tester.drag(find.byType(LogTile).first, const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      if (action == 'Behalten') {
        expect(repository.deleted, isEmpty);
        expect(refreshes, 0);
      }
      expect(find.byType(LogTile), findsNWidgets(2));
    }
    expect(repository.deleted, [8]);
    expect(refreshes, 1);
    pending.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<LogTile>(find.byType(LogTile)).log.id, 7);
    expect(find.text('Eintrag gelöscht'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting in the detail asks first and refreshes the list', (
    tester,
  ) async {
    final repository = _Repository();
    final initial = Logbook([_sample(2, id: 8), _sample(1, id: 7)]);
    final current = ValueNotifier(initial);
    addTearDown(current.dispose);
    await _show(
      tester,
      ValueListenableBuilder<Logbook>(
        valueListenable: current,
        builder: (context, book, _) => HistoryScreen(
          book: book,
          repository: repository,
          onRefresh: () async => current.value = Logbook([initial.logs.first]),
        ),
      ),
    );
    await _tap(tester, find.text('Stopp 2'));
    await tester.tap(find.byTooltip('Voriger Stopp'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Behalten'));
    await tester.pumpAndSettle();
    expect(repository.deleted, isEmpty);
    expect(_detail, findsOneWidget);

    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    expect(repository.deleted, [7]);
    expect(find.byType(EntryDetailScreen), findsNothing);
    expect(tester.widget<LogTile>(find.byType(LogTile)).log.id, 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed delete keeps the stop and says so', (tester) async {
    var refreshes = 0;
    await _show(
      tester,
      HistoryScreen(
        book: Logbook([_sample(1, id: 8)]),
        repository: _Repository(fails: true),
        onRefresh: () async => refreshes++,
      ),
    );
    await _tap(tester, find.text('Stopp 1'));
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Löschen nicht möglich'), findsWidgets);
    expect(_detail, findsOneWidget);
    expect(refreshes, 0);
  });

  testWidgets('an empty book offers the first entry', (tester) async {
    await _show(
      tester,
      HistoryScreen(book: Logbook([]), onRefresh: () async {}),
    );
    expect(find.byType(TextField), findsNothing);
    await _tap(tester, find.text('Eintrag anlegen'));
    expect(find.byType(ManualEntryScreen), findsOneWidget);
  });
}
