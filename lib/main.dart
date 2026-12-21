import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'platform/platform.dart';
import 'screens/shell.dart';
import 'services/fuel_log_repository.dart';
import 'services/legacy_migration.dart';
import 'services/remote/remote_backup.dart';
import 'services/theme_preference.dart';
import 'theme/app_theme.dart';

export 'screens/shell.dart' show MainShell;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Fira Sans Extra Condensed',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  runApp(const DieselDuselApp());
}

class DieselDuselApp extends StatefulWidget {
  const DieselDuselApp({super.key});

  @override
  State<DieselDuselApp> createState() => _DieselDuselAppState();
}

class _DieselDuselAppState extends State<DieselDuselApp> {
  final _theme = ThemePreference();
  final _repository = FuelLogRepository();
  late final _remote = RemoteBackupService(repository: _repository);
  late final Future<MigrationReport?> _start = _prepare();

  /// The migration reads the old file before anything else opens it.
  Future<MigrationReport?> _prepare() async {
    try {
      await preparePlatform();
    } catch (_) {
      // For example private browsing. The shell then shows its error state.
    }
    try {
      await _theme.load();
    } on Exception {
      // The device's brightness is a fine default.
    }
    try {
      return await LegacyMigration(_repository).run();
    } catch (_) {
      // The shell shows its own error state if the database is unreadable.
      return null;
    } finally {
      unawaited(_remote.load());
    }
  }

  @override
  void dispose() {
    _remote.dispose();
    _theme.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ThemeScope(
      notifier: _theme,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: _theme,
        builder: (context, mode, _) => MaterialApp(
          title: 'DieselDusel',
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('de', 'DE')],
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode,
          themeAnimationDuration: AppMotion.slow,
          home: FutureBuilder<MigrationReport?>(
            future: _start,
            builder: (context, snapshot) =>
                snapshot.connectionState == ConnectionState.done
                ? MainShell(
                    repository: _repository,
                    remote: _remote,
                    migration: snapshot.data,
                  )
                : const Scaffold(),
          ),
        ),
      ),
    );
  }
}
