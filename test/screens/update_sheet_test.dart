import 'package:dieseldusel/services/updater.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/update_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Updater extends AppUpdater {
  UpdatePhase now = UpdatePhase.available;
  double share = 0;
  String? problem;
  bool later = false;
  int updates = 0;
  int cancels = 0;

  void change(void Function() change) {
    change();
    notifyListeners();
  }

  @override
  UpdatePhase get phase => now;
  @override
  double get progress => share;
  @override
  String? get error => problem;
  @override
  bool get postponed => later;
  @override
  AppRelease get release => AppRelease(
    version: '3.1.0',
    apk: Uri.parse('https://github.com/a.apk'),
    size: 21000000,
    digest: '0' * 64,
    notes: List.filled(12, '- Schnellere Statistik und mehr').join('\n'),
  );
  @override
  Future<void> postpone() async => change(() => later = true);
  @override
  Future<void> update() async => updates++;
  @override
  void cancel() => cancels++;
}

void main() {
  for (final (scale, reduced, dark) in [
    (1.0, false, true),
    (2.0, true, false),
  ]) {
    testWidgets('card and sheet follow the update at $scale×', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      final updater = _Updater();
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
          home: Scaffold(body: UpdateCard(updater: updater)),
        ),
      );
      await tester.tap(find.text('Version 3.1.0 ist da'));
      await tester.pumpAndSettle();
      expect(find.textContaining('21 MB'), findsOneWidget);
      await tester.tap(find.text('Jetzt aktualisieren'));
      expect(updater.updates, 1);

      updater.change(() {
        updater.now = UpdatePhase.downloading;
        updater.share = 0.42;
      });
      await tester.pumpAndSettle();
      expect(find.text('42 %'), findsOneWidget);
      await tester.tap(find.text('Anhalten'));
      expect(updater.cancels, 1);

      updater.change(() {
        updater.now = UpdatePhase.available;
        updater.problem = 'Der Download braucht eine Internetverbindung.';
      });
      await tester.pumpAndSettle();
      expect(find.text('Weiter laden'), findsOneWidget);
      expect(find.textContaining('Internetverbindung'), findsOneWidget);
      expect(find.text('Stattdessen im Browser laden'), findsOneWidget);

      updater.change(() {
        updater.now = UpdatePhase.installing;
        updater.share = 1;
        updater.problem = null;
      });
      await tester.pumpAndSettle();
      expect(find.text('Installation erneut öffnen'), findsOneWidget);
      expect(tester.takeException(), isNull);

      Navigator.pop(tester.element(find.byType(UpdateSheet)));
      updater.change(() => updater.now = UpdatePhase.available);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Später'));
      await tester.pumpAndSettle();
      expect(find.text('Version 3.1.0 ist da'), findsNothing);
    });
  }
}
