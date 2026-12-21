import 'package:dieseldusel/models/fuel_log.dart';
import 'package:dieseldusel/models/logbook.dart';
import 'package:dieseldusel/screens/berechnungsgrundlagen_screen.dart';
import 'package:dieseldusel/screens/entry_detail.dart';
import 'package:dieseldusel/screens/statistics.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/liquid.dart';
import 'package:dieseldusel/widgets/stat_card.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FuelLog _sample(int month, {int? id, bool missing = false, int year = 2025}) {
  return FuelLog(
    id: id,
    date: '$year-${month.toString().padLeft(2, '0')}-10',
    totalKm: 100000 + 500 * month,
    tripKm: 500,
    liters: missing ? 0 : 35,
    costs: missing ? 0 : 70,
    euroPerLiter: 0,
    consumptionBordcomputer: 6.8,
  );
}

Future<void> _show(
  WidgetTester tester,
  Widget screen, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(scale == 1 ? 360 : 320, 780);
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
      home: screen,
    ),
  );
}

Future<void> _open(
  WidgetTester tester,
  Logbook book, {
  double scale = 1,
}) async {
  await _show(
    tester,
    StatisticsScreen(book: book, onRefresh: () async {}),
    scale: scale,
  );
  await tester.pumpAndSettle();
}

/// The page itself, not one of the horizontal selectors.
final _page = find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down,
);

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    maxScrolls: 30,
    scrollable: _page.first,
  );
  await tester.ensureVisible(target.first);
  // The period picker stays pinned above the content.
  final top = tester.getTopLeft(target.first).dy;
  if (top < 150) {
    await tester.drag(_page.first, Offset(0, 170 - top));
  }
  await tester.pumpAndSettle();
  expect(target, findsOneWidget);
}

/// The test font is wide, so chips and segments may need scrolling first.
Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _toTop(WidgetTester tester) async {
  await tester.drag(_page.first, const Offset(0, 3000));
  await tester.pumpAndSettle();
}

Future<void> _choosePeriod(WidgetTester tester, String label) async {
  await _tap(
    tester,
    find.descendant(
      of: find.byType(PinnedHeaderSliver),
      matching: find.text(label),
    ),
  );
  await _toTop(tester);
}

Finder _figure(String text) =>
    find.descendant(of: find.byType(FittedBox), matching: find.text(text));

List<double> _readings(WidgetTester tester) => [
  for (final spot
      in tester
          .widget<LineChart>(find.byType(LineChart))
          .data
          .lineBarsData
          .single
          .spots)
    spot.y,
];

void main() {
  final book = Logbook([
    for (var month = 12; month > 0; month--)
      _sample(month, missing: month == 1),
  ]);

  for (final scale in [1.0, 2.0]) {
    testWidgets('statistics use the same totals and readings at $scale×', (
      tester,
    ) async {
      await _open(tester, book, scale: scale);
      expect(_figure('7,0'), findsOneWidget);
      expect(_readings(tester), hasLength(11));

      // 770 € over the eleven months since the first valid stop.
      await _scrollTo(tester, find.text('Ausgaben je Monat'));
      expect(_figure('70'), findsOneWidget);
      final tanks = tester.widgetList<LiquidTank>(find.byType(LiquidTank));
      expect(tanks.map((tank) => tank.level), [0, ...List.filled(11, 1)]);
      await _tap(tester, find.byType(LiquidTank).last);
      expect(find.text('Dezember 2025'), findsOneWidget);
      expect(_figure('70,00'), findsWidgets);
      expect(find.text('500 km'), findsOneWidget);
      expect(find.text('35,0 L'), findsOneWidget);
      await _tap(tester, find.byType(LiquidTank).first);
      expect(find.text('Kein Tankstopp'), findsOneWidget);

      await _scrollTo(tester, _figure('770,00'));
      await _scrollTo(tester, _figure('5.500'));
      await _scrollTo(tester, _figure('385,0'));
      await _scrollTo(tester, find.text('Ø Literpreis'));
      expect(_figure('2,000'), findsWidgets);

      await _choosePeriod(tester, 'Gesamt');
      await _scrollTo(tester, _figure('770,00'));
      await _scrollTo(tester, find.textContaining('unvollständiger Tankstopp'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('every calculation is explained at $scale×', (tester) async {
      await _open(tester, book, scale: scale);
      await tester.tap(find.byTooltip('Berechnungsgrundlagen'));
      await tester.pumpAndSettle();
      expect(find.byType(BerechnungsgrundlagenScreen), findsOneWidget);
      expect(find.text('385,0 L'), findsWidgets);
      expect(find.text('7,00'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Unvollständige Einträge'),
        300,
        scrollable: _page.last,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('every metric uses weighted values for the period and a month', (
    tester,
  ) async {
    await _open(
      tester,
      Logbook([
        _sample(2).copyWith(costs: 120, liters: 60, tripKm: 1000),
        _sample(2).copyWith(costs: 15, liters: 15, tripKm: 500),
      ]),
    );
    await _tap(tester, find.text('Literpreis'));
    // 135 € / 75 L, not the mean of 1 and 2.
    expect(_figure('1,800'), findsOneWidget);
    expect(_readings(tester), [1, 2]);

    await _scrollTo(tester, find.text('Ausgaben je Monat'));
    await _tap(tester, find.byType(LiquidTank).last);
    expect(find.text('Februar 2025'), findsOneWidget);
    expect(_figure('135,00'), findsWidgets);
    expect(find.text('1,800 €/L'), findsOneWidget);

    await _toTop(tester);
    await _tap(tester, find.text('Kosten').first);
    expect(_figure('9,00'), findsOneWidget);
    expect(_readings(tester), [3, 12]);
    await _scrollTo(tester, find.text('9,00 €/100 km'));
  });

  testWidgets('touching the chart reads one stop until it is released', (
    tester,
  ) async {
    await _open(
      tester,
      Logbook([
        for (var month = 6; month > 0; month--)
          _sample(month).copyWith(liters: 30.0 + month),
      ]),
    );
    final chart = tester.getRect(find.byType(LineChart));
    await tester.tapAt(chart.centerRight - const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(find.text('10. Juni 2025'), findsOneWidget);
    expect(find.text('10.06.2025'), findsOneWidget);
    expect(find.text('7,20 L/100 km'), findsOneWidget);
    expect(_figure('7,2'), findsOneWidget);
    expect(find.text('0,5 L/100 km über deinem Schnitt'), findsOneWidget);

    final finger = await tester.startGesture(chart.center);
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveTo(chart.centerLeft);
    await tester.pumpAndSettle();
    expect(find.text('10. Januar 2025'), findsOneWidget);
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('Ø Verbrauch'), findsOneWidget);
    expect(_figure('6,7'), findsOneWidget);
    expect(find.text('10.01.2025'), findsNothing);
  });

  testWidgets('a running year is compared with the same section only', (
    tester,
  ) async {
    await _open(
      tester,
      Logbook([
        for (var month = 3; month > 0; month--)
          _sample(month, year: 2026).copyWith(liters: 30),
        for (var month = 12; month > 3; month--)
          _sample(month).copyWith(liters: 60),
        for (var month = 3; month > 0; month--) _sample(month),
      ]),
    );
    await _choosePeriod(tester, '2026');
    expect(
      find.text('1,0 L/100 km weniger als im gleichen Zeitraum 2025'),
      findsOneWidget,
    );
    // Nothing was recorded in 2024.
    await _choosePeriod(tester, '2025');
    expect(find.text('Aus 12 Tankstopps'), findsOneWidget);
  });

  testWidgets('a year in the comparison becomes the period', (tester) async {
    await _open(
      tester,
      Logbook([
        for (final year in [2025, 2024])
          for (var month = 4; month > 0; month--)
            _sample(month, year: year).copyWith(costs: year - 1950),
      ]),
    );
    await _scrollTo(tester, find.text('Jahre im Vergleich'));
    final rows = find.ancestor(
      of: find.text('4 Stopps'),
      matching: find.byType(InkWell),
    );
    await tester.ensureVisible(rows.last);
    await tester.pumpAndSettle();
    await tester.tap(rows.last);
    await tester.pumpAndSettle();
    // Back at the top with the four stops of 2024.
    expect(find.text('Aus 4 Tankstopps'), findsOneWidget);
    await _scrollTo(tester, _figure('296,00'));
  });

  testWidgets('a record opens its stop and a saved change reloads the book', (
    tester,
  ) async {
    final repository = FuelLogRepository();
    var refreshes = 0;
    await _show(
      tester,
      StatisticsScreen(
        book: Logbook([
          _sample(3, id: 3),
          _sample(2, id: 2).copyWith(tripKm: 640),
          _sample(1, id: 1),
        ]),
        repository: repository,
        onRefresh: () async => refreshes++,
      ),
    );
    await tester.pumpAndSettle();
    for (final saved in [false, true]) {
      await _scrollTo(tester, find.text('Längste Strecke'));
      expect(_figure('640'), findsOneWidget);
      await tester.tap(find.text('Längste Strecke'));
      await tester.pumpAndSettle();
      final detail = tester.widget<EntryDetailScreen>(
        find.byType(EntryDetailScreen),
      );
      expect(detail.log.id, 2);
      expect(detail.repository, same(repository));
      Navigator.pop(tester.element(find.byType(EntryDetailScreen)), saved);
      await tester.pumpAndSettle();
      expect(refreshes, saved ? 1 : 0);
    }
  });

  testWidgets('the period survives a reload unless its year is gone', (
    tester,
  ) async {
    final both = [_sample(2), _sample(1), _sample(5, year: 2024)];
    await _open(tester, Logbook(both));
    await _choosePeriod(tester, '2024');
    expect(find.text('Aus einem Tankstopp'), findsOneWidget);
    await _open(tester, Logbook(both));
    expect(find.text('Aus einem Tankstopp'), findsOneWidget);
    await _open(tester, Logbook(both.take(2)));
    expect(find.text('Aus 2 Tankstopps'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading, unreadable, empty and incomplete books stay distinct', (
    tester,
  ) async {
    Future<void> state(Logbook book, Finder expected) async {
      await _show(tester, StatisticsScreen(book: book, onRefresh: () async {}));
      await tester.pump(const Duration(seconds: 1));
      expect(expected, findsOneWidget);
      expect(find.byType(MetricSwitch), findsNothing);
      expect(find.text('Gesamt'), findsNothing);
    }

    await state(Logbook.loading(), find.byType(LinearProgressIndicator));
    await state(
      Logbook.failed(),
      find.text('Fahrtenbuch konnte nicht geladen werden'),
    );
    await state(Logbook([]), find.text('Noch keine Tankstopps'));
    await state(
      Logbook([_sample(1, missing: true)]),
      find.text('Noch keine Auswertung'),
    );
  });

  testWidgets('the metric switch scrolls to large labels and is announced', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var metric = DrivingMetric.consumption;
    await _show(
      tester,
      Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => MetricSwitch(
            metric: metric,
            onChanged: (value) => setState(() => metric = value),
          ),
        ),
      ),
      scale: 2,
    );
    await _tap(tester, find.text('Literpreis'));
    await _tap(tester, find.text('Kosten'));
    expect(metric, DrivingMetric.cost);
    expect(tester.getRect(find.text('Kosten')).right, lessThan(320));
    expect(
      tester.getSemantics(find.text('Kosten')),
      isSemantics(
        label: 'Kosten je 100 km',
        isSelected: true,
        isButton: true,
        hasTapAction: true,
      ),
    );
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('many stops get a weighted trend above their readings', (
    tester,
  ) async {
    final logs = [
      for (var i = 0; i < 60; i++)
        _sample(
          i % 12 + 1,
          year: 2020 + i ~/ 12,
        ).copyWith(liters: i.isEven ? 30 : 40, tripKm: i.isEven ? 400 : 600),
    ];
    await _show(
      tester,
      Scaffold(
        body: TrendChart(logs: logs, metric: DrivingMetric.consumption),
      ),
    );
    await tester.pumpAndSettle();
    final charts = tester.widgetList<LineChart>(find.byType(LineChart));
    expect(charts, hasLength(2));
    final trend = charts.last.data.lineBarsData.single.spots;
    // Five even and four odd stops: 310 L over 4400 km.
    expect(trend[4].y, closeTo(310 / 44, 1e-9));
    expect(trend, hasLength(60));
  });
}
