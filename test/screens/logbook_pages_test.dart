import 'dart:async';
import 'dart:io';

import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/models/scan_photo.dart';
import 'package:dieseldusel/screens/entry_detail.dart';
import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:dieseldusel/screens/history.dart';
import 'package:dieseldusel/screens/home.dart';
import 'package:dieseldusel/screens/statistics.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/image_storage_service.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/log_tile.dart';
import 'package:dieseldusel/widgets/photo_viewer.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoImages extends ImageStorageService {
  _NoImages() : super.forDirectory(Directory.systemTemp);

  @override
  Future<List<ScanPhoto>> getImages(int entryId) async => const [];
}

class _Repository extends FuelLogRepository {
  _Repository() : super(imageStorageService: _NoImages());

  final deleted = <int>[];

  @override
  Future<int> deleteLog(int id) async {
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
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(scale == 1 ? 360 : 320, 780);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: screen,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    200,
    maxScrolls: 15,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(find.text(label), findsOneWidget);
}

void main() {
  final book = Logbook([
    for (var month = 12; month > 0; month--)
      _sample(month, missing: month == 1),
  ]);

  for (final scale in [1.0, 2.0]) {
    testWidgets('a new logbook links to backups at $scale×', (tester) async {
      var opens = 0;
      var refreshes = 0;
      await _show(
        tester,
        HomeScreen(
          book: Logbook([]),
          onRefresh: () async {
            refreshes++;
          },
          onOpenImport: () => opens++,
        ),
        scale: scale,
      );
      const action = 'Daten & Backup öffnen';
      await _scrollTo(tester, action);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(opens, 1);
      expect(refreshes, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'dashboard uses all valid stops and charts the last ten at $scale×',
      (tester) async {
        await _show(
          tester,
          HomeScreen(book: book, onRefresh: () async {}),
          scale: scale,
        );
        expect(find.text('Scannen'), findsOneWidget);
        expect(find.text('Manuell'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(FittedBox),
            matching: find.text('7,0'),
          ),
          findsOneWidget,
        );
        final chart = tester.widget<LineChart>(find.byType(LineChart));
        expect(chart.data.lineBarsData.single.spots, hasLength(10));
        await _scrollTo(tester, '770,00 €');
        expect(find.text('5.500 km'), findsOneWidget);
        await _scrollTo(tester, 'Literpreis fehlt');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'statistics use the same totals and grouped readings at $scale×',
      (tester) async {
        await _show(
          tester,
          StatisticsScreen(book: book, onRefresh: () async {}),
          scale: scale,
        );
        expect(
          find.descendant(
            of: find.byType(FittedBox),
            matching: find.text('7,0'),
          ),
          findsOneWidget,
        );
        final chart = tester.widget<LineChart>(find.byType(LineChart));
        expect(chart.data.lineBarsData.single.spots, hasLength(11));
        await tester.tap(find.text('Monate'));
        await tester.pumpAndSettle();
        expect(find.byType(BarChart), findsOneWidget);
        await _scrollTo(tester, 'Dezember 2025');
        await tester.tap(find.text('Jahre'));
        await tester.pumpAndSettle();
        await _scrollTo(tester, '770,00 €');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'history finds German dates and isolates incomplete rows at $scale×',
      (tester) async {
        await _show(
          tester,
          HistoryScreen(book: book, onRefresh: () async {}),
          scale: scale,
        );
        final field = find.byType(TextField);
        for (final query in ['10.12.2025', '106.000', 'stopp 12']) {
          await tester.enterText(field, query);
          await tester.pumpAndSettle();
          expect(find.byType(LogTile), findsOneWidget);
          expect(find.text('Stopp 12'), findsOneWidget);
        }
        await tester.tap(find.byTooltip('Suche löschen'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ohne Statistik (1)'));
        await tester.pumpAndSettle();
        expect(find.byType(LogTile), findsOneWidget);
        expect(find.text('Stopp 1'), findsOneWidget);
        expect(find.text('Menge fehlt'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'metric selection uses the same weighted values in period charts',
    (tester) async {
      final values = Logbook([
        _sample(2).copyWith(costs: 120, liters: 60, tripKm: 1000),
        _sample(2).copyWith(costs: 15, liters: 15, tripKm: 500),
      ]);
      await _show(
        tester,
        StatisticsScreen(book: values, onRefresh: () async {}),
      );
      await tester.tap(find.byTooltip('Kennzahl wählen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Literpreis'));
      await tester.pumpAndSettle();
      expect(find.text('1,800'), findsOneWidget);
      final curve = tester.widget<LineChart>(find.byType(LineChart));
      expect(curve.data.lineBarsData.single.spots.map((point) => point.y), [
        1,
        2,
      ]);
      await tester.tap(find.text('Monate'));
      await tester.pumpAndSettle();
      BarChartRodData rod() => tester
          .widget<BarChart>(find.byType(BarChart))
          .data
          .barGroups
          .single
          .barRods
          .single;
      expect(rod().toY, 1.8);
      await tester.tap(find.byTooltip('Kennzahl wählen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kosten je 100 km'));
      await tester.pumpAndSettle();
      expect(rod().toY, 9);
      expect(find.text('9,00 €/100 km'), findsOneWidget);
    },
  );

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
    await tester.tap(find.text('Mit Fotos (2)'));
    await tester.pumpAndSettle();
    expect(find.byType(LogTile), findsNWidgets(2));
    await tester.tap(find.byTooltip('Nach Jahr filtern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2024'));
    await tester.pumpAndSettle();
    final selected = tester.widget<LogTile>(find.byType(LogTile));
    expect(selected.log.id, 7);
    expect(selected.photos.single.kind, PhotoKind.legacy);
    await tester.tap(find.byType(PhotoThumbnail));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.byTooltip('Nächstes Foto'), findsNothing);
  });

  for (final scale in [1.0, 2.0]) {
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
      await tester.ensureVisible(find.text('10.03.2025'));
      await tester.tap(find.text('10.03.2025'));
      await tester.pumpAndSettle();
      expect(find.byType(EntryDetailScreen), findsOneWidget);
      expect(find.byType(PhotoThumbnail), findsNWidgets(2));
      await tester.ensureVisible(find.byType(PhotoThumbnail).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PhotoThumbnail).last);
      await tester.pumpAndSettle();
      expect(find.text('Beleg'), findsOneWidget);
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Vergrößern'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Zoom zurücksetzen'), findsOneWidget);
      await tester.tap(find.byTooltip('Vorheriges Foto'));
      await tester.pumpAndSettle();
      expect(find.text('Cockpit'), findsOneWidget);
      expect(find.byTooltip('Vergrößern'), findsOneWidget);
      await tester.tap(find.byTooltip('Schließen'));
      await tester.pumpAndSettle();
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

  testWidgets('an unreadable book is distinct from an empty one', (
    tester,
  ) async {
    await _show(
      tester,
      HomeScreen(
        book: Logbook.failed(),
        onRefresh: () async {},
        onOpenImport: () => fail('Unexpected import'),
      ),
    );
    expect(
      find.text('Fahrtenbuch konnte nicht geladen werden'),
      findsOneWidget,
    );
    expect(find.text('Daten & Backup öffnen'), findsNothing);
    expect(find.text('Noch kein Tankstopp'), findsNothing);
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
    expect(tester.takeException(), isNull);
  });
}
