import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/logbook.dart';
import '../services/fuel_log_repository.dart';
import '../services/updater.dart';
import '../theme/app_theme.dart';
import '../services/scan_preferences.dart';
import '../widgets/app_ui.dart';
import '../widgets/backup_panel.dart';
import 'scan_settings.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.book,
    required this.repository,
    required this.onRefresh,
    this.isActive = true,
    this.backupKey,
  });

  final bool isActive;
  final Key? backupKey;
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
                  'Alle ${widget.book.logs.length} Einträge und ihre lokalen Fotos gehen dauerhaft verloren. Ein ZIP-Backup kannst du vorher unter „Daten & Backup“ erstellen.',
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
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 690),
            child: RefreshIndicator(
              onRefresh: widget.onRefresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(AppSpacing.page),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PageIntro(key: widget.backupKey, title: 'Einstellungen'),
                    const SizedBox(height: AppSpacing.lg),
                    BackupPanel(
                      book: widget.book,
                      repository: widget.repository,
                      onRefresh: widget.onRefresh,
                      isActive: widget.isActive,
                      onBusy: (busy) => setState(() => _busy = busy),
                    ),
                    const Divider(height: 32),
                    Text(
                      'Fotos & Erfassung',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                      title: const Text('Scan-Fotos behalten'),
                      subtitle: Text(
                        _loadError
                            ? 'Einstellung konnte nicht geladen werden.'
                            : 'Cockpit und Beleg beim Speichern lokal ablegen. Du kannst das pro Tankstopp ändern.',
                      ),
                      value: _savePhotos ?? false,
                      onChanged: _saving || _savePhotos == null
                          ? null
                          : _setSavePhotos,
                    ),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                      leading: const Icon(Icons.document_scanner_outlined),
                      title: const Text('Scan & Profil'),
                      subtitle: const Text('OpenRouter, Modell und Name'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push<bool>(
                        context,
                        MaterialPageRoute(builder: (_) => const ScanSettings()),
                      ),
                    ),
                    const Divider(height: 32),
                    _Version(isActive: widget.isActive),
                    const SizedBox(height: 24),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      label: const Text('Alle Fahrten löschen'),
                      onPressed: _busy || widget.book.logs.isEmpty
                          ? null
                          : _clear,
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Version extends StatefulWidget {
  const _Version({required this.isActive});
  final bool isActive;
  @override
  State<_Version> createState() => _VersionState();
}

class _VersionState extends State<_Version> {
  String _version = '';
  String? _status;
  bool _checking = false;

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

  Future<void> _check() async {
    setState(() => _checking = true);
    final result = await AppUpdater.checkForUpdate();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = switch (result.status) {
        UpdateCheckStatus.upToDate => 'App ist aktuell',
        UpdateCheckStatus.networkError =>
          'Update-Prüfung derzeit nicht möglich',
        UpdateCheckStatus.noRelease => 'Kein Update gefunden',
        UpdateCheckStatus.updateAvailable =>
          'Version ${result.latestVersion} verfügbar',
      };
    });
    bool active() =>
        mounted && widget.isActive && ModalRoute.of(context)?.isCurrent == true;
    if (result.update != null &&
        result.status == UpdateCheckStatus.updateAvailable &&
        active()) {
      await AppUpdater.showUpdateDialog(
        context,
        result.update!,
        canShow: active,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
          title: Text('DieselDusel $_version'),
          subtitle: Text(
            AppUpdater.enabled
                ? (_status ?? 'Nach Updates suchen')
                : 'Separate Vorschau mit eigenem Fahrtenbuch',
          ),
          leading: Icon(
            Icons.local_gas_station_rounded,
            color: Theme.of(context).colorScheme.primary,
          ),
          trailing: AppUpdater.enabled ? const Icon(Icons.sync_rounded) : null,
          onTap: AppUpdater.enabled && !_checking ? _check : null,
        ),
        if (_checking) const LinearProgressIndicator(),
      ],
    );
  }
}
