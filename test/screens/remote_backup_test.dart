import 'dart:io';

import 'package:dieseldusel/screens/remote_backup_screen.dart';
import 'package:dieseldusel/screens/remote_setup.dart';
import 'package:dieseldusel/services/fuel_log_repository.dart';
import 'package:dieseldusel/services/remote/remote_backup.dart';
import 'package:dieseldusel/theme/app_theme.dart';
import 'package:dieseldusel/widgets/remote_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Remote extends RemoteBackupService {
  _Remote({this.vault = false, this.google = false, this.open = false})
    : super(repository: FuelLogRepository());

  final bool vault;

  /// Google can be chosen, and its vault opens without a password.
  final bool google;
  final bool open;
  final calls = <String>[];
  RemoteTarget? target;
  RemoteBackupState _state = const RemoteBackupState(phase: RemotePhase.off);

  @override
  RemoteBackupState get state => _state;

  void set(RemoteBackupState state) {
    _state = state;
    notifyListeners();
  }

  @override
  bool get offersGoogle => google;
  @override
  void prepareGoogle() {}
  @override
  Future<RemoteTarget> chooseGoogle() async =>
      const RemoteTarget.google('anna@example.com');
  @override
  Future<void> signIn() async {
    calls.add('sign in');
    set(const RemoteBackupState(phase: RemotePhase.pending, isGoogle: true));
  }

  @override
  Future<RemoteProbe> probe(RemoteTarget target) async {
    this.target = target;
    if (target.password == 'falsch') {
      throw const RemoteBackupException('Anmeldung abgelehnt.');
    }
    return RemoteProbe(
      hasVault: vault,
      insecureLocal: false,
      snapshotCount: vault ? 3 : 0,
      needsPassphrase: !open,
    );
  }

  @override
  Future<void> connect(
    RemoteTarget target, {
    required String? passphrase,
  }) async {
    calls.add('connect $passphrase');
    set(
      const RemoteBackupState(
        phase: RemotePhase.idle,
        host: 'cloud.test',
        user: 'anna',
      ),
    );
  }

  @override
  Future<void> backupNow() async {
    calls.add('backup');
    set(
      RemoteBackupState(
        phase: RemotePhase.idle,
        host: 'cloud.test',
        user: 'anna',
        lastSuccess: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> setAuto(bool value) async => calls.add('auto $value');

  @override
  Future<List<RemoteSnapshot>> snapshots() async => [
    RemoteSnapshot(name: 'a', createdAt: DateTime.utc(2026, 12, 1, 12)),
  ];

  @override
  Future<T> withSnapshotZip<T>(
    RemoteSnapshot snapshot,
    Future<T> Function(File zip) action, {
    void Function(double progress)? onProgress,
  }) async => throw const RemoteBackupException('Stand nicht lesbar.');

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    set(const RemoteBackupState(phase: RemotePhase.off));
  }
}

Future<void> _show(
  WidgetTester tester,
  _Remote remote, {
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(scale == 1 ? 360 : 320, 800);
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
      home: RemoteBackupScreen(
        remote: remote,
        repository: FuelLogRepository(),
        onRestored: () async => remote.calls.add('restored'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.scrollUntilVisible(
    field,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(field, value);
  await tester.pump();
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('a new vault needs a confirmed password at $scale×', (
      tester,
    ) async {
      final remote = _Remote();
      await _show(tester, remote, scale: scale);
      await _enter(tester, 'Adresse deiner Nextcloud', 'cloud.test/');
      await _enter(tester, 'Benutzername', 'anna');
      await _enter(tester, 'App-Passwort', 'falsch');
      await _tap(tester, find.text('Verbindung prüfen'));
      expect(find.text('Anmeldung abgelehnt.'), findsOneWidget);
      await _enter(tester, 'App-Passwort', 'richtig');
      await _tap(tester, find.text('Verbindung prüfen'));
      expect(
        remote.target!.url,
        'https://cloud.test/remote.php/dav/files/anna',
      );

      final save = find.widgetWithText(FilledButton, 'Verschlüsselt sichern');
      await _enter(tester, 'Backup-Passwort', 'vier gute alte Wörter');
      await _enter(tester, 'Backup-Passwort wiederholen', 'vertippt');
      await _tap(tester, find.byType(Checkbox));
      await _tap(tester, save);
      expect(remote.calls, isEmpty);
      await _enter(
        tester,
        'Backup-Passwort wiederholen',
        'vier gute alte Wörter',
      );
      await _tap(tester, save);
      expect(remote.calls, ['connect vier gute alte Wörter', 'backup']);
      expect(find.text('Alles gesichert'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an existing vault opens without overwriting anything', (
    tester,
  ) async {
    final remote = _Remote(vault: true);
    await _show(tester, remote);
    await _enter(tester, 'Adresse deiner Nextcloud', 'cloud.test');
    await _enter(tester, 'Benutzername', 'anna');
    await _enter(tester, 'App-Passwort', 'richtig');
    await _tap(tester, find.text('Verbindung prüfen'));
    expect(find.text('Backup gefunden'), findsOneWidget);
    expect(find.text('Backup-Passwort wiederholen'), findsNothing);
    await _enter(tester, 'Backup-Passwort', 'kurz');
    await _tap(tester, find.text('Backup öffnen'));
    // A new phone must not push its empty logbook before a restore.
    expect(remote.calls, ['connect kurz']);
    // Getting the logbook back comes first here, not another upload.
    expect(find.text('Backup gefunden'), findsOneWidget);
    expect(find.text('Neuester Stand'), findsOneWidget);
    await _tap(tester, find.text('Fahrtenbuch wiederherstellen'));
    expect(find.text('Stand nicht lesbar.'), findsOneWidget);
    expect(remote.calls, isNot(contains('restored')));
  });

  testWidgets('the keyboard leads from the password to its repetition', (
    tester,
  ) async {
    await _show(tester, _Remote());
    await _enter(tester, 'Adresse deiner Nextcloud', 'cloud.test');
    await _enter(tester, 'Benutzername', 'anna');
    await _enter(tester, 'App-Passwort', 'richtig');
    await _tap(tester, find.text('Verbindung prüfen'));
    await tester.showKeyboard(
      find.widgetWithText(TextFormField, 'Backup-Passwort'),
    );
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    final repeat = find.descendant(
      of: find.widgetWithText(TextFormField, 'Backup-Passwort wiederholen'),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(repeat).focusNode.hasFocus, isTrue);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('Google Drive needs no password but offers one at $scale×', (
      tester,
    ) async {
      final remote = _Remote(google: true);
      await _show(tester, remote, scale: scale);
      await _tap(tester, find.text('Google Drive'));
      expect(remote.target!.isGoogle, isTrue);
      expect(find.textContaining('anna@example.com'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      await _tap(tester, find.byType(Switch));
      expect(find.byType(TextFormField), findsNWidgets(2));
      await _tap(tester, find.byType(Switch));
      await _tap(tester, find.text('Backup starten'));
      expect(remote.calls, ['connect null', 'backup']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an own password for Google Drive reaches the service', (
    tester,
  ) async {
    final remote = _Remote(google: true);
    await _show(tester, remote);
    await _tap(tester, find.text('Google Drive'));
    await _tap(tester, find.byType(Switch));
    await _enter(tester, 'Backup-Passwort', 'vier gute alte Wörter');
    await _enter(
      tester,
      'Backup-Passwort wiederholen',
      'vier gute alte Wörter',
    );
    await _tap(tester, find.byType(Checkbox));
    await _tap(tester, find.text('Verschlüsselt sichern'));
    expect(remote.calls, ['connect vier gute alte Wörter', 'backup']);
  });

  testWidgets('a backup in Google Drive opens right after signing in', (
    tester,
  ) async {
    final remote = _Remote(google: true, vault: true, open: true);
    await _show(tester, remote);
    await _tap(tester, find.text('Google Drive'));
    expect(remote.calls, ['connect null']);
    expect(find.text('Fahrtenbuch wiederherstellen'), findsOneWidget);
  });

  testWidgets('a protected backup in Google Drive asks for its password', (
    tester,
  ) async {
    final remote = _Remote(google: true, vault: true);
    await _show(tester, remote);
    await _tap(tester, find.text('Google Drive'));
    expect(find.textContaining('In deinem Google Drive'), findsOneWidget);
    await _enter(tester, 'Backup-Passwort', 'geheim');
    await _tap(tester, find.text('Backup öffnen'));
    expect(remote.calls, ['connect geheim']);
  });

  testWidgets('an ended Google permission can be renewed', (tester) async {
    final remote = _Remote(google: true);
    remote.set(
      const RemoteBackupState(
        phase: RemotePhase.failed,
        isGoogle: true,
        needsSignIn: true,
        error: 'Melde dich noch einmal an.',
      ),
    );
    await _show(tester, remote);
    await _tap(tester, find.text('Bei Google anmelden'));
    expect(remote.calls, ['sign in']);
    expect(find.text('Bei Google anmelden'), findsNothing);
  });

  testWidgets('status, switch and disconnect reach the service', (
    tester,
  ) async {
    final remote = _Remote();
    remote.set(
      const RemoteBackupState(
        phase: RemotePhase.failed,
        host: 'cloud.test',
        error: 'Server nicht erreichbar.',
      ),
    );
    await _show(tester, remote);
    expect(find.text('Server nicht erreichbar.'), findsOneWidget);
    await _tap(tester, find.text('Automatisch sichern'));
    await _tap(tester, find.text('Verbindung trennen'));
    await tester.tap(find.text('Trennen'));
    await tester.pumpAndSettle();
    expect(remote.calls, ['auto false', 'disconnect']);
    expect(find.byType(RemoteSetup), findsOneWidget);
  });

  test('presets produce the WebDAV folder', () {
    expect(
      RemotePreset.nextcloud.url('https://c.de/index.php/apps/files', 'a b'),
      'https://c.de/remote.php/dav/files/a%20b',
    );
    expect(
      RemotePreset.nextcloud.url('c.de/remote.php/dav/files/x/', 'x'),
      'https://c.de/remote.php/dav/files/x',
    );
    expect(RemotePreset.synology.url('nas:5006/b/', 'x'), 'https://nas:5006/b');
    expect(
      RemotePreset.other.url('http://10.0.0.2/d', 'x'),
      'http://10.0.0.2/d',
    );
  });

  test('moments read naturally', () {
    final now = DateTime(2026, 12, 21, 20, 30);
    String at(DateTime d) => describeMoment(d, now: now);
    expect(at(DateTime(2026, 12, 21, 20, 29, 45)), 'gerade eben');
    expect(at(DateTime(2026, 12, 21, 20, 5)), 'vor 25 Minuten');
    expect(at(DateTime(2026, 12, 21, 7, 5)), 'heute um 07:05');
    expect(at(DateTime(2026, 12, 20, 23, 5)), 'gestern um 23:05');
    expect(at(DateTime(2026, 12, 3, 23, 5)), 'am 03.12.2026');
  });
}
