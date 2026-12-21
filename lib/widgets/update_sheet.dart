import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/updater.dart';
import '../theme/app_theme.dart';
import 'liquid.dart';
import 'motion.dart';

Future<void> showUpdateSheet(BuildContext context, AppUpdater updater) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => UpdateSheet(updater: updater),
    );

/// A quiet note in the cockpit. It replaces the former dialog at app start.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, required this.updater});

  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final release = updater.release;
        final hidden =
            release == null ||
            updater.postponed ||
            updater.phase == UpdatePhase.checking;
        final loading = updater.phase == UpdatePhase.downloading;
        return SmoothHeight(
          child: hidden
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.lg),
                  child: Material(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(AppRadii.large),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => showUpdateSheet(context, updater),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.system_update_rounded,
                              color: scheme.onSecondaryContainer,
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Version ${release.version} ist da',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: scheme.onSecondaryContainer,
                                        ),
                                  ),
                                  Text(
                                    loading
                                        ? '${(updater.progress * 100).floor()} % geladen'
                                        : 'Ansehen und aktualisieren',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSecondaryContainer,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (loading)
                              const SizedBox(width: 48, height: 48)
                            else
                              IconButton(
                                tooltip: 'Später',
                                color: scheme.onSecondaryContainer,
                                icon: const Icon(Icons.close_rounded),
                                onPressed: updater.postpone,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class UpdateSheet extends StatelessWidget {
  const UpdateSheet({super.key, required this.updater});

  final AppUpdater updater;

  Future<void> _open(Uri uri) async {
    if (uri.scheme == 'https') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final release = updater.release;
        if (release == null) return const SizedBox(height: 120);
        final loading = updater.phase == UpdatePhase.downloading;
        final installing = updater.phase == UpdatePhase.installing;
        final started = updater.progress > 0;
        final loaded = updater.progress >= 1;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Version ${release.version}',
                          style: theme.textTheme.headlineSmall,
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          loading
                              ? 'Du kannst die App dabei weiter benutzen.'
                              : '${release.sizeLabel}. Zum Installieren schließt sich die App, öffne sie danach einfach wieder. Fahrten und Fotos bleiben erhalten.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        if (updater.error case final error?)
                          Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.md),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                error,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.error,
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: AppSpacing.lg),
                        SmoothHeight(
                          child: loading || installing
                              ? _Tank(
                                  progress: updater.progress,
                                  label: installing || loaded
                                      ? 'Wird installiert'
                                      : 'Wird geladen',
                                )
                              : MarkdownBody(
                                  data: release.notes,
                                  styleSheet: MarkdownStyleSheet.fromTheme(
                                    theme,
                                  ),
                                  onTapLink: (_, href, _) {
                                    final uri = Uri.tryParse(href ?? '');
                                    if (uri != null) _open(uri);
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (loading)
                  OutlinedButton(
                    onPressed: updater.cancel,
                    child: const Text('Anhalten'),
                  )
                else
                  FilledButton(
                    onPressed: updater.update,
                    child: Text(
                      installing
                          ? 'Installation erneut öffnen'
                          : loaded
                          ? 'Installieren'
                          : started
                          ? 'Weiter laden'
                          : 'Jetzt aktualisieren',
                    ),
                  ),
                if (updater.error != null)
                  TextButton(
                    onPressed: () => _open(release.apk),
                    child: const Text('Stattdessen im Browser laden'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The download fills a tank, like everything else that fills up in this app.
class _Tank extends StatelessWidget {
  const _Tank({required this.progress, required this.label});

  final double progress;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface;
    final percent = '${(progress * 100).floor()} %';
    return Semantics(
      label: label,
      value: percent,
      excludeSemantics: true,
      child: SizedBox(
        height: 136 * MediaQuery.textScalerOf(context).scale(16) / 16,
        child: LiquidTank(
          level: progress,
          waveHeight: 5,
          borderRadius: BorderRadius.circular(AppRadii.large),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  percent,
                  style: theme.textTheme.displaySmall?.copyWith(color: color),
                ),
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
