import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../services/legacy_migration.dart';
import '../services/remote/remote_backup.dart';
import '../services/scan_preferences.dart';
import '../services/theme_preference.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/motion.dart';
import '../widgets/pill_switch.dart';
import '../widgets/remote_status.dart';
import '../widgets/update_sheet.dart';
import 'scan_settings.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.book,
    required this.repository,
    required this.onRefresh,
    required this.onOpenData,
    required this.onOpenRemote,
    this.remote,
    this.updater,
  });

  final RemoteBackupService? remote;
  final AppUpdater? updater;
  final VoidCallback onOpenData;
  final VoidCallback onOpenRemote;
  final Logbook book;
  final FuelLogRepository repository;
  final Future<void> Function() onRefresh;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _savePhotos;
  bool _saving = false;
  bool _busy = false;
  bool _loadError = false;

  @override
  void initState() {
    super.initState();
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    try {
      final prefs = await ScanPreferences.load();
      if (mounted) {
        setState(() => _savePhotos = prefs.keepPhotos);
      }
    } catch (_) {
      if (mounted) setState(() => _loadError = true);
    }
  }

  Future<void> _setSavePhotos(bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final prefs = await ScanPreferences.load();
      await prefs.setKeepPhotos(value);
      if (mounted) setState(() => _savePhotos = value);
    } catch (_) {
      if (mounted) {
        _message('Foto-Einstellung konnte nicht gespeichert werden.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _clear() async {
    if (_busy || widget.book.logs.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        bool understood = false;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            scrollable: true,
            title: const Text('Fahrtenbuch leeren?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Alle ${widget.book.logs.length} Einträge und ihre Fotos werden von diesem Gerät gelöscht. Sicherungen in deinem Remote-Backup bleiben erhalten.',
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text(
                    'Ich möchte alle Daten auf diesem Gerät löschen.',
                  ),
                  value: understood,
                  onChanged: (v) =>
                      setDialogState(() => understood = v ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Abbrechen'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
                onPressed: understood
                    ? () => Navigator.pop(context, true)
                    : null,
                child: const Text('Alles löschen'),
              ),
            ],
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.clearAll();
      try {
        await LegacyMigration(widget.repository).discardCopy();
      } on Exception {
        // The logbook itself is already empty.
      }
      await widget.onRefresh();
      if (mounted) _message('Fahrtenbuch geleert');
    } catch (_) {
      if (mounted) _message('Fahrtenbuch konnte nicht geleert werden.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = widget.book;
    final appearance = ThemeScope.maybeOf(context);
    return LogbookPage(
      onRefresh: widget.onRefresh,
      header: const PageIntro(title: 'Mehr'),
      children: [
        const SizedBox(height: AppSpacing.lg),
        if (widget.remote case final remote?) ...[
          PressScale(
            child: _RemoteCard(remote: remote, onTap: widget.onOpenRemote),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        _Group(
          children: [
            ListTile(
              leading: const Icon(Icons.folder_zip_outlined),
              title: const Text('Dateien'),
              subtitle: const Text('Import, Export und ZIP-Backup'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onOpenData,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader(title: 'Erfassung'),
        const SizedBox(height: AppSpacing.sm),
        _Group(
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.photo_library_outlined),
              title: const Text('Scan-Fotos behalten'),
              subtitle: Text(
                _loadError
                    ? 'Einstellung konnte nicht geladen werden.'
                    : 'Speichert Cockpit und Beleg zum Tankstopp',
              ),
              value: _savePhotos ?? false,
              onChanged: _saving || _savePhotos == null ? null : _setSavePhotos,
            ),
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Scan & Profil'),
              subtitle: const Text('OpenRouter, Modell und Name'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push<bool>(
                context,
                sharedAxisRoute((_) => const ScanSettings()),
              ),
            ),
          ],
        ),
        if (appearance != null) ...[
          const SizedBox(height: AppSpacing.xl),
          const SectionHeader(title: 'Darstellung'),
          const SizedBox(height: AppSpacing.sm),
          PillSwitch(
            values: ThemeMode.values,
            value: appearance.value,
            label: (mode) => switch (mode) {
              ThemeMode.system => 'Automatisch',
              ThemeMode.light => 'Hell',
              ThemeMode.dark => 'Dunkel',
            },
            onChanged: appearance.choose,
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader(title: 'App'),
        const SizedBox(height: AppSpacing.sm),
        _Group(
          children: [
            _Version(updater: widget.updater),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Lizenzen'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'DieselDusel',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            label: const Text('Alle Fahrten löschen'),
            onPressed: _busy || book.logs.isEmpty ? null : _clear,
          ),
        ),
      ],
    );
  }
}

/// One quiet surface for rows that belong together.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(AppRadii.large),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _RemoteCard extends StatelessWidget {
  const _RemoteCard({required this.remote, required this.onTap});

  final RemoteBackupService remote;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) {
        final state = remote.state;
        final safe = state.isConfigured && state.phase != RemotePhase.failed;
        final color = safe ? AppColors.onFuel : scheme.onSecondaryContainer;
        return Material(
          borderRadius: BorderRadius.circular(AppRadii.large),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              color: safe ? null : scheme.secondaryContainer,
              gradient: safe
                  ? const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [AppColors.fuelTop, AppColors.fuelBottom],
                    )
                  : null,
            ),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Row(
                  children: [
                    Icon(remoteIcon(state.phase), color: color, size: 32),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Remote-Backup',
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: color,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            state.phase == RemotePhase.off
                                ? remote.offersGoogle
                                      ? 'Sichere dein Fahrtenbuch in Google Drive oder auf deinem Server'
                                      : 'Sichere dein Fahrtenbuch auf deinem eigenen Server'
                                : describeRemote(state),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: color,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: color),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Version extends StatefulWidget {
  const _Version({this.updater});
  final AppUpdater? updater;
  @override
  State<_Version> createState() => _VersionState();
}

class _VersionState extends State<_Version> {
  String _version = '';
  late final _updater =
      widget.updater ?? (AppUpdater.enabled ? AppUpdater.instance : null);

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _version = '${info.version} (${info.buildNumber})');
      }
    } catch (_) {
      // The update action remains available without the version caption.
    }
  }

  Future<void> _open(AppUpdater updater) async {
    if (updater.release == null) {
      await updater.check();
      if (updater.release == null) return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      await showUpdateSheet(context, updater);
    }
  }

  String _describe(AppUpdater updater) => switch (updater.phase) {
    UpdatePhase.checking => 'Sucht nach Updates',
    UpdatePhase.current => 'App ist aktuell',
    UpdatePhase.downloading =>
      'Update wird geladen, ${(updater.progress * 100).floor()} %',
    UpdatePhase.installing => 'Update wird installiert',
    UpdatePhase.available => 'Version ${updater.release!.version} ist da',
    UpdatePhase.idle => updater.error ?? 'Nach Updates suchen',
  };

  @override
  Widget build(BuildContext context) {
    final title = Text('DieselDusel $_version');
    const icon = Icon(Icons.local_gas_station_outlined);
    final updater = _updater;
    if (updater == null) {
      return ListTile(
        leading: icon,
        title: title,
        subtitle: const Text(
          kIsWeb
              ? 'Web-Version, nach dem Neuladen aktuell'
              : 'Separate Vorschau mit eigenem Fahrtenbuch',
        ),
      );
    }
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final checking = updater.phase == UpdatePhase.checking;
        return Column(
          children: [
            ListTile(
              leading: icon,
              title: title,
              subtitle: Text(_describe(updater)),
              trailing: updater.release == null
                  ? const Icon(Icons.sync_rounded)
                  : Badge(
                      smallSize: 10,
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      child: const Icon(Icons.system_update_rounded),
                    ),
              onTap: checking ? null : () => _open(updater),
            ),
            if (checking) const LinearProgressIndicator(),
          ],
        );
      },
    );
  }
}
