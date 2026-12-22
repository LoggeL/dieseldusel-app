import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/screens/home.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/liquid.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FuelLog _stop(int month, {double liters = 35, double costs = 70}) => FuelLog(
  id: month,
  date: '2025-${month.toString().padLeft(2, '0')}-10',
  totalKm: 100000 + 500 * month,
  tripKm: 500,
  liters: liters,
  costs: costs,
  euroPerLiter: 0,
);

Future<void> _show(
  WidgetTester tester,
  Widget screen, {
  double scale = 1,
  bool dark = true,
  bool reduced = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(scale == 1 ? 360 : 320, 780);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduced,
        ),
        child: child!,
      ),
      home: screen,
    ),
  );
  await tester.pumpAndSettle();
}

double _level(WidgetTester tester) =>
    tester.widget<LiquidTank>(find.byType(LiquidTank)).level;

void main() {
  // December is the thirsty one, January has no readings at all.
  final book = Logbook([
    _stop(12, liters: 45, costs: 99),
    for (var month = 11; month > 1; month--) _stop(month),
    _stop(1, liters: 0, costs: 0),
  ]);

  for (final scale in [1.0, 2.0]) {
    for (final dark in [true, false]) {
      testWidgets(
        'cockpit shows the last fill against all valid stops at $scale× '
        '${dark ? 'dark' : 'light'}',
        (tester) async {
          await _show(
            tester,
            HomeScreen(book: book, onRefresh: () async {}),
            scale: scale,
            dark: dark,
          );
          expect(find.text('9,0'), findsOneWidget);
          expect(find.text('1,8 über deinem Schnitt von 7,2'), findsOneWidget);
          expect(_level(tester), greaterThan(0.6));
          final chart = tester.widget<LineChart>(find.byType(LineChart));
          expect(chart.data.lineBarsData.first.spots, hasLength(11));
          await tester.scrollUntilVisible(
            find.text('Letzter Tankstopp'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('swiping the tank changes the metric and the fuel level', (
    tester,
  ) async {
    await _show(tester, HomeScreen(book: book, onRefresh: () async {}));
    await tester.fling(find.byType(LiquidTank), const Offset(-200, 0), 900);
    await tester.pumpAndSettle();
    expect(find.text('2,200'), findsOneWidget);
    await tester.fling(find.byType(LiquidTank), const Offset(200, 0), 900);
    await tester.pumpAndSettle();
    expect(find.text('9,0'), findsOneWidget);
  });

  testWidgets('reduced motion shows final values at once', (tester) async {
    await _show(
      tester,
      HomeScreen(book: book, onRefresh: () async {}),
      reduced: true,
    );
    expect(find.text('9,0'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('an empty logbook offers both ways to bring old data', (
    tester,
  ) async {
    final opened = <String>[];
    await _show(
      tester,
      HomeScreen(
        book: Logbook([]),
        onRefresh: () async {},
        onOpenImport: () => opened.add('file'),
        onOpenRemote: () => opened.add('server'),
      ),
      scale: 2,
    );
    for (final label in [
      'Aus Datei übernehmen',
      'Aus Backup wiederherstellen',
    ]) {
      await tester.scrollUntilVisible(
        find.text(label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
    }
    expect(opened, ['file', 'server']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unreadable book is distinct from an empty one', (
    tester,
  ) async {
    await _show(
      tester,
      HomeScreen(book: Logbook.failed(), onRefresh: () async {}),
    );
    expect(
      find.text('Fahrtenbuch konnte nicht geladen werden'),
      findsOneWidget,
    );
    expect(find.text('Noch kein Tankstopp'), findsNothing);
  });

  testWidgets('incomplete entries alone never produce a gauge', (tester) async {
    await _show(
      tester,
      HomeScreen(
        book: Logbook([_stop(1, liters: 0, costs: 0)]),
        onRefresh: () async {},
      ),
    );
    expect(find.byType(LiquidTank), findsNothing);
    expect(find.text('Noch keine Auswertung'), findsOneWidget);
  });
}
