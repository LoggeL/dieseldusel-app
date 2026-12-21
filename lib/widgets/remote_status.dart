import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/remote/remote_backup.dart';
import '../theme/app_theme.dart';
import 'motion.dart';

/// "gerade eben", "vor 5 Minuten", "heute, 14:02", "am 03.12.2026".
String describeMoment(DateTime moment, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final local = moment.toLocal();
  final age = current.difference(local);
  if (age.inMinutes < 1) return 'gerade eben';
  if (age.inMinutes < 60) {
    return age.inMinutes == 1
        ? 'vor einer Minute'
        : 'vor ${age.inMinutes} Minuten';
  }
  final time = DateFormat('HH:mm').format(local);
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(local.year, local.month, local.day);
  final days = (today.difference(day).inHours / 24).round();
  if (days == 0) return 'heute um $time';
  if (days == 1) return 'gestern um $time';
  return 'am ${DateFormat('dd.MM.yyyy').format(local)}';
}

String describeRemote(RemoteBackupState state) => switch (state.phase) {
  RemotePhase.loading => 'Wird geladen',
  RemotePhase.off => 'Nicht eingerichtet',
  RemotePhase.running => 'Sicherung läuft',
  RemotePhase.failed => 'Letzte Sicherung fehlgeschlagen',
  RemotePhase.pending =>
    state.auto
        ? 'Neue Änderungen werden gleich gesichert'
        : 'Neue Änderungen sind noch nicht gesichert',
  RemotePhase.idle => switch (state.lastSuccess) {
    final date? => 'Gesichert ${describeMoment(date)}',
    null => 'Bereit für die erste Sicherung',
  },
};

IconData remoteIcon(RemotePhase phase) => switch (phase) {
  RemotePhase.idle => Icons.cloud_done_rounded,
  RemotePhase.running => Icons.cloud_upload_rounded,
  RemotePhase.pending => Icons.cloud_queue_rounded,
  RemotePhase.failed => Icons.cloud_off_rounded,
  _ => Icons.cloud_outlined,
};

class RemoteStatusButton extends StatelessWidget {
  const RemoteStatusButton({
    super.key,
    required this.remote,
    required this.onPressed,
    this.color,
  });

  final RemoteBackupService remote;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) {
        final state = remote.state;
        final failed = state.phase == RemotePhase.failed;
        return IconButton(
          tooltip: 'Remote-Backup: ${describeRemote(state)}',
          onPressed: onPressed,
          icon: AnimatedSwitcher(
            duration: AppMotion.of(context, AppMotion.base),
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: Icon(
              remoteIcon(state.phase),
              key: ValueKey(state.phase),
              color: failed ? scheme.error : color ?? scheme.onSurface,
            ),
          ),
        );
      },
    );
  }
}

/// One quiet, dismissible hint while the logbook exists only on this phone.
class RemoteNudge extends StatefulWidget {
  const RemoteNudge({super.key, required this.remote, required this.onSetUp});

  final RemoteBackupService remote;
  final VoidCallback onSetUp;

  @override
  State<RemoteNudge> createState() => _RemoteNudgeState();
}

class _RemoteNudgeState extends State<RemoteNudge> {
  static const _key = 'remote_hint_dismissed';
  bool _hidden = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _hidden = prefs.getBool(_key) ?? false);
  }

  Future<void> _dismiss() async {
    setState(() => _hidden = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: widget.remote,
      builder: (context, _) => SmoothHeight(
        child: _hidden || widget.remote.state.phase != RemotePhase.off
            ? const SizedBox(width: double.infinity)
            : Container(
                margin: const EdgeInsets.only(top: AppSpacing.xl),
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(AppRadii.large),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dein Fahrtenbuch liegt nur ${kIsWeb ? 'in diesem Browser' : 'auf diesem Handy'}.',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                    Wrap(
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onSecondaryContainer,
                            padding: const EdgeInsets.only(right: 16),
                          ),
                          onPressed: widget.onSetUp,
                          child: const Text('Remote-Backup einrichten'),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onSecondaryContainer
                                .withValues(alpha: 0.8),
                          ),
                          onPressed: _dismiss,
                          child: const Text('Nicht jetzt'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
