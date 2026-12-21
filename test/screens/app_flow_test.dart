import 'dart:async';

import 'package:dieseldusel/main.dart';
import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/import_plan.dart';
import 'package:dieseldusel/screens/history.dart';
import 'package:dieseldusel/screens/home.dart';
import 'package:dieseldusel/screens/settings.dart';
import 'package:dieseldusel/screens/statistics.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/import_service.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/import_preview.dart';
import 'package:dieseldusel/widgets/restore_preview.dart';
import 'package:dieseldusel/services/full_backup.dart';
import 'package:dieseldusel/screens/scan_settings.dart';
import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository extends FuelLogRepository {
  final reads = <Completer<List<FuelLog>>>[];

  @override
  Future<List<FuelLog>> getAllLogs() {
    final read = Completer<List<FuelLog>>();
    reads.add(read);
    return read.future;
  }
}

final _log = FuelLog(
  date: '2025-01-02',
  totalKm: 5100,
  tripKm: 505,
  liters: 42.025,
  costs: 70,
  euroPerLiter: 0,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'DieselDusel',
      packageName: 'de.logge.dieseldusel',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  Future<void> start(
    WidgetTester tester,
    Widget home, {
    double scale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 800),
            textScaler: TextScaler.linear(scale),
          ),
          child: home,
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'all tabs share one read and a slow refresh never overwrites a newer save',
    (tester) async {
      final repository = _Repository();
      await start(tester, MainShell(repository: repository));
      expect(repository.reads, hasLength(1));
      HomeScreen home() => tester.widget(find.byType(HomeScreen));
      expect(home().book.isLoading, isTrue);
      final refresh = home().onRefresh();
      repository.reads.last.complete([_log]);
      await refresh;
      await tester.pump();
      repository.reads.first.complete([]);
      await tester.pumpAndSettle();
      final book = home().book;
      expect(book.logs.single, same(_log));
      expect(
        tester
            .widget<HistoryScreen>(
              find.byType(HistoryScreen, skipOffstage: false),
            )
            .book,
        same(book),
      );
      expect(
        tester
            .widget<StatisticsScreen>(
              find.byType(StatisticsScreen, skipOffstage: false),
            )
            .book,
        same(book),
      );
      expect(
        tester
            .widget<SettingsScreen>(
              find.byType(SettingsScreen, skipOffstage: false),
            )
            .book,
        same(book),
      );
      expect(repository.reads, hasLength(2));
    },
  );

  testWidgets(
    'empty book and missing scan access lead directly to the right settings',
    (tester) async {
      final repository = _Repository();
      await start(tester, MainShell(repository: repository));
      repository.reads.single.complete([]);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tankstopp erfassen'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Einstellungen öffnen'));
      await tester.tap(find.text('Einstellungen öffnen'));
      await tester.pumpAndSettle();
      final keyField = find.ancestor(
        of: find.text('OpenRouter API-Key'),
        matching: find.byType(TextFormField),
      );
      expect(tester.getCenter(keyField).dy, inInclusiveRange(0, 720));
      await tester.tap(keyField);
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(ScanSettings), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ManualEntryScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Aus Datei übernehmen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aus Datei übernehmen'));
      await tester.pumpAndSettle();
      expect(find.text('Daten importieren').hitTestable(), findsOneWidget);
      expect(repository.reads, hasLength(1));
    },
  );

  testWidgets('photo retention defaults on and stores an explicit opt-out', (
    tester,
  ) async {
    final repository = _Repository();
    await start(tester, MainShell(repository: repository));
    repository.reads.single.complete([_log]);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune_outlined));
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(SwitchListTile, 'Scan-Fotos behalten');
    await tester.ensureVisible(tile);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('save_scan_images'),
      isFalse,
    );
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    await tester.ensureVisible(find.text('Alle Fahrten löschen'));
    await tester.tap(find.text('Alle Fahrten löschen'));
    await tester.pumpAndSettle();
    final delete = find.widgetWithText(FilledButton, 'Alles löschen');
    expect(tester.widget<FilledButton>(delete).onPressed, isNull);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(repository.reads, hasLength(1));
  });

  testWidgets(
    'ZIP restore can add only photos, preserve conflicts and cancel',
    (tester) async {
      await start(tester, const Scaffold(), scale: 2);
      final entries = ImportPlan.compare(stored: [_log], incoming: [_log]);
      Future<void> preview(int additions) async {
        final result = showModalBottomSheet<bool>(
          context: tester.element(find.byType(Scaffold)),
          isScrollControlled: true,
          builder: (_) => RestorePreview(
            filename: 'backup.zip',
            plan: FullBackupPlan(
              entries: entries,
              imageCount: 3,
              newImageCount: additions,
              conflictCount: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 abweichendes Foto'), findsOneWidget);
        if (additions == 0) {
          expect(find.text('Fotos ergänzen'), findsNothing);
          await tester.tap(find.text('Schließen'));
        } else {
          expect(find.text('Fotos ergänzen'), findsOneWidget);
          await tester.tap(find.text('Fotos ergänzen'));
        }
        await tester.pumpAndSettle();
        expect(await result, additions > 0);
      }

      await preview(2);
      await preview(0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings stay scrollable at double text size', (tester) async {
    final repository = _Repository();
    await start(tester, MainShell(repository: repository), scale: 2);
    repository.reads.single.complete([_log]);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Alle Fahrten löschen'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the preview names rejected rows, preserves duplicates and requires confirmation',
    (tester) async {
      final incomplete = _log.copyWith(liters: 0, costs: 0);
      final logs = [_log, _log, incomplete];
      final parsed = ImportParseResult(
        logs: logs,
        skippedRows: 1,
        rejectedRows: const [
          ImportRowRejection(
            rowNumber: 5,
            values: [],
            reasons: ['Datum fehlt.'],
          ),
        ],
      );
      bool? choice;
      Future<void> preview(List<FuelLog> stored) async {
        final context = tester.element(find.byType(Scaffold));
        final result = showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          builder: (_) => ImportPreview(
            filename: 'test.csv',
            parsed: parsed,
            plan: ImportPlan.compare(stored: stored, incoming: logs),
          ),
        );
        await tester.pumpAndSettle();
        result.then((value) => choice = value);
      }

      await start(tester, const Scaffold(), scale: 2);
      await preview([_log]);
      expect(find.text('2 Einträge ergänzen'), findsOneWidget);
      expect(find.textContaining('Zeile 5'), findsOneWidget);
      expect(find.textContaining('doppelt'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(choice, isFalse);
      await preview([]);
      await tester.tap(find.text('3 Einträge ergänzen'));
      await tester.pumpAndSettle();
      expect(choice, isTrue);
      await preview(logs);
      expect(find.text('Schließen'), findsOneWidget);
      expect(find.textContaining('Einträge ergänzen'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
