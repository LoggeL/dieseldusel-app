import 'dart:async';

import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../services/fuel_log_repository.dart';
import '../services/full_backup.dart';
import '../services/remote/remote_backup.dart';
import '../theme/app_theme.dart';
import '../widgets/app_ui.dart';
import '../widgets/liquid.dart';
import '../widgets/remote_status.dart';
import '../widgets/restore_preview.dart';
import 'remote_setup.dart';

class RemoteBackupScreen extends StatelessWidget {
  const RemoteBackupScreen({
    super.key,
    required this.remote,
    required this.repository,
    required this.onRestored,
  });

  final RemoteBackupService remote;
  final FuelLogRepository repository;
  final Future<void> Function() onRestored;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) {
        final state = remote.state;
        return PageTransitionSwitcher(
          duration: AppMotion.of(context, AppMotion.slow),
          transitionBuilder: (child, animation, secondary) =>
              SharedAxisTransition(
                animation: animation,
                secondaryAnimation: secondary,
                transitionType: SharedAxisTransitionType.scaled,
                fillColor: Theme.of(context).scaffoldBackgroundColor,
                child: child,
              ),
          child: state.isConfigured
              ? _Connected(
                  key: const ValueKey('connected'),
                  remote: remote,
                  repository: repository,
                  onRestored: onRestored,
                )
              : state.phase == RemotePhase.loading
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : RemoteSetup(key: const ValueKey('setup'), remote: remote),
        );
      },
    );
  }
}

class _Connected extends StatefulWidget {
  const _Connected({
    super.key,
    required this.remote,
    required this.repository,
    required this.onRestored,
  });

  final RemoteBackupService remote;
  final FuelLogRepository repository;
  final Future<void> Function() onRestored;

  @override
  State<_Connected> createState() => _ConnectedState();
}

class _ConnectedState extends State<_Connected> {
  List<RemoteSnapshot>? _snapshots;
  String? _listError;
  String? _restoring;
  DateTime? _listedFor;
  bool _loading = false;

  /// Google wants a new sign-in before the list can be read.
  bool _locked = false;

  RemoteBackupService get _remote => widget.remote;

  @override
  void initState() {
    super.initState();
    _remote.addListener(_afterBackup);
    _list();
  }

  @override
  void dispose() {
    _remote.removeListener(_afterBackup);
    super.dispose();
  }

  /// A finished backup adds a version to the list below.
  void _afterBackup() {
    final last = _remote.state.lastSuccess;
    if (_remote.state.phase == RemotePhase.idle && last != _listedFor) _list();
  }

  Future<void> _list() async {
    if (_loading) return;
    _loading = true;
    _listedFor = _remote.state.lastSuccess;
    try {
      final snapshots = await _remote.snapshots();
      if (mounted) {
        setState(() {
          _snapshots = snapshots;
          _listError = null;
          _locked = false;
        });
      }
    } on RemoteBackupException catch (error) {
      if (mounted) {
        setState(() {
          _listError = error.message;
          _locked = error is RemoteSignInRequired;
        });
      }
    } finally {
      _loading = false;
    }
  }

  void _say(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _signIn() async {
    try {
      await _remote.signIn();
      await _list();
    } on RemoteBackupException catch (error) {
      if (mounted) _say(error.message);
    }
  }

  Future<void> _backup() async {
    HapticFeedback.lightImpact();
    try {
      await _remote.backupNow();
      HapticFeedback.mediumImpact();
    } on RemoteBackupException catch (error) {
      if (mounted) _say(error.message);
    }
  }

  Future<void> _restore(RemoteSnapshot snapshot) async {
    if (_restoring != null) return;
    setState(() => _restoring = snapshot.name);
    final name = _label(snapshot);
    try {
      final result = await _remote.withSnapshotZip(snapshot, (zip) async {
        final backup = FullBackup(widget.repository);
        final plan = await backup.preview(zip);
        if (!mounted) return null;
        final confirmed = await showModalBottomSheet<bool>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (_) => RestorePreview(filename: 'Stand $name', plan: plan),
        );
        return confirmed == true ? backup.restore(zip) : null;
      });
      if (result == null) return;
      await widget.onRestored();
      HapticFeedback.mediumImpact();
      if (mounted) {
        final count = result.entries.newCount;
        _say(
          '$count ${count == 1 ? 'Tankstopp' : 'Tankstopps'} und '
          '${result.newImageCount} ${result.newImageCount == 1 ? 'Foto' : 'Fotos'} wiederhergestellt',
        );
      }
    } on RemoteBackupException catch (error) {
      if (mounted) _say(error.message);
    } on FormatException catch (error) {
      if (mounted) _say(error.message);
    } on Exception {
      if (mounted) {
        _say(
          'Wiederherstellung abgebrochen. Dein Fahrtenbuch ist unverändert.',
        );
      }
    } finally {
      if (mounted) setState(() => _restoring = null);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Verbindung trennen?'),
        content: Text(
          'Dieses Gerät sichert dann nicht mehr. Die Sicherungen ${_remote.state.isGoogle ? 'in deinem Google Drive' : 'auf deinem Server'} bleiben liegen und lassen sich mit ${_remote.state.hasPassphrase ? 'deinem Backup-Passwort' : 'deiner Google-Anmeldung'} wieder öffnen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Verbunden bleiben'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Trennen'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _remote.disconnect();
  }

  static String _label(RemoteSnapshot snapshot) =>
      DateFormat('dd.MM.yyyy, HH:mm').format(snapshot.createdAt.toLocal());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final state = _remote.state;
    final running = state.phase == RemotePhase.running;
    final snapshots = _snapshots;
    final blocked = running || _restoring != null;
    // Connected to an existing vault from a phone that never saved to it:
    // here people came to get something back, not to upload.
    final found =
        state.phase == RemotePhase.idle &&
            state.lastSuccess == null &&
            snapshots != null &&
            snapshots.isNotEmpty
        ? snapshots.first
        : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Remote-Backup')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 690),
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.page),
            children: [
              _StatusTank(
                state: state,
                found: found == null ? null : _label(found),
              ),
              const SizedBox(height: AppSpacing.md),
              if (state.error case final error?) ...[
                StatusBanner(
                  title: 'Noch nicht gesichert',
                  message: error,
                  icon: Icons.cloud_off_rounded,
                  isError: true,
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (_locked || state.needsSignIn) ...[
                FilledButton.icon(
                  onPressed: blocked ? null : _signIn,
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('Bei Google anmelden'),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (found != null) ...[
                FilledButton.icon(
                  onPressed: blocked ? null : () => _restore(found),
                  icon: const Icon(Icons.cloud_download_outlined),
                  label: Text(
                    _restoring == null
                        ? 'Fahrtenbuch wiederherstellen'
                        : 'Stand wird geladen',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (found != null ||
                  _locked ||
                  state.needsSignIn ||
                  state.phase == RemotePhase.idle)
                OutlinedButton.icon(
                  onPressed: blocked ? null : _backup,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Jetzt sichern'),
                )
              else
                FilledButton.icon(
                  onPressed: blocked ? null : _backup,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(running ? 'Sicherung läuft' : 'Jetzt sichern'),
                ),
              const SizedBox(height: AppSpacing.sm),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Automatisch sichern'),
                subtitle: const Text('Nach jeder Änderung am Fahrtenbuch'),
                value: state.auto,
                onChanged: (value) {
                  HapticFeedback.selectionClick();
                  _remote.setAuto(value);
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              const SectionHeader(title: 'Gesicherte Stände'),
              const SizedBox(height: AppSpacing.xs),
              if (_listError case final error?)
                Text(error, style: TextStyle(color: scheme.onSurfaceVariant))
              else if (snapshots == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
                  child: LinearProgressIndicator(),
                )
              else if (snapshots.isEmpty)
                Text(
                  'Nach der ersten Sicherung kannst du hier jeden Stand zurückholen.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                )
              else
                for (final (index, snapshot) in snapshots.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _label(snapshot),
                      style: AppNumerals.style(21, color: scheme.onSurface),
                    ),
                    subtitle: index == 0 ? const Text('Neuester Stand') : null,
                    trailing: _restoring == snapshot.name
                        ? const SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : TextButton(
                            onPressed: _restoring != null || running
                                ? null
                                : () => _restore(snapshot),
                            child: const Text('Ansehen'),
                          ),
                  ),
              const SizedBox(height: AppSpacing.xl),
              Text(
                'Verbunden mit ${state.host ?? 'deinem Server'}'
                '${state.user == null ? '' : ' als ${state.user}'}. '
                '${state.hasPassphrase ? 'Alles wird vor dem Hochladen auf diesem Gerät verschlüsselt.' : 'Deine Google-Anmeldung schützt das Backup. Lösche den Ordner „DieselDusel“ in Google Drive nicht.'}'
                '${state.insecureLocal ? ' Die Verbindung im Heimnetz läuft ohne TLS.' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: scheme.error,
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: running || _restoring != null ? null : _disconnect,
                  child: const Text('Verbindung trennen'),
                ),
              ),
              const NavigationClearance(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The upload fills the tank. At rest it is full once everything is safe.
class _StatusTank extends StatelessWidget {
  const _StatusTank({required this.state, this.found});

  final RemoteBackupState state;

  /// When the newest version of an existing vault was saved, if this phone
  /// has only just met it.
  final String? found;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    return Semantics(
      liveRegion: true,
      child: SizedBox(
        height: 130 + 60 * scale,
        child: LiquidTank(
          waveHeight: 10,
          borderRadius: BorderRadius.circular(AppRadii.hero),
          level: switch (state.phase) {
            RemotePhase.running => 0.12 + 0.88 * (state.progress ?? 0),
            RemotePhase.idle when found != null => 0.55,
            RemotePhase.idle => state.lastSuccess == null ? 0.12 : 1,
            RemotePhase.pending => 0.55,
            _ => 0.12,
          },
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  remoteIcon(state.phase),
                  size: 34,
                  color: scheme.onSurface,
                ),
                const Spacer(),
                Text(
                  switch (state.phase) {
                    RemotePhase.running =>
                      '${((state.progress ?? 0) * 100).round()} %',
                    RemotePhase.idle when state.lastSuccess != null =>
                      'Alles gesichert',
                    RemotePhase.idle when found != null => 'Backup gefunden',
                    RemotePhase.failed => 'Sicherung offen',
                    RemotePhase.pending => 'Änderungen warten',
                    _ => 'Bereit',
                  },
                  maxLines: 1,
                  style: AppNumerals.style(38, color: scheme.onSurface),
                ),
                const SizedBox(height: 2),
                Text(
                  found == null
                      ? describeRemote(state)
                      : 'Neuester Stand vom $found',
                  maxLines: 2,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
