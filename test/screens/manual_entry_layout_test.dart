import 'package:dieseldusel/screens/manual_entry.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<void> setViewport(
    WidgetTester tester, {
    required Size size,
    double devicePixelRatio = 1,
  }) async {
    tester.view.devicePixelRatio = devicePixelRatio;
    tester.view.physicalSize = size * devicePixelRatio;
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
  }

  Widget buildSubject({double textScale = 1}) {
    return MaterialApp(
      theme: AppTheme.dark,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: const ManualEntryScreen(),
      ),
    );
  }

  testWidgets('form content remains visible above the sticky save bar', (
    tester,
  ) async {
    await setViewport(tester, size: const Size(360, 800));
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    expect(find.text('Tankstopp erfassen'), findsOneWidget);
    expect(find.text('Fahrt'), findsOneWidget);
    expect(find.text('Tankstopp speichern'), findsOneWidget);

    final sectionTop = tester.getTopLeft(find.text('Fahrt')).dy;
    final saveBarTop = tester.getTopLeft(find.text('Tankstopp speichern')).dy;
    expect(sectionTop, lessThan(saveBarTop));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow viewport and 200 percent text do not overflow', (
    tester,
  ) async {
    await setViewport(tester, size: const Size(320, 720));
    await tester.pumpWidget(buildSubject(textScale: 2));
    await tester.pumpAndSettle();

    expect(find.text('Tankstopp speichern'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
