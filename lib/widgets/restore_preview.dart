import 'package:flutter/material.dart';

import '../services/full_backup.dart';
import '../theme/app_theme.dart';
import 'app_ui.dart';

class RestorePreview extends StatelessWidget {
  const RestorePreview({super.key, required this.filename, required this.plan});

  final String filename;
  final FullBackupPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entries = plan.entries;
    final canRestore = entries.newCount > 0 || plan.newImageCount > 0;
    final conflicts = plan.conflictCount;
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
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      canRestore
                          ? 'Backup einspielen?'
                          : conflicts == 0
                          ? 'Alles vorhanden'
                          : 'Keine Ergänzungen',
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      filename,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 18),
                    _SummaryRow(
                      icon: Icons.local_gas_station_outlined,
                      label: 'Tankstopps',
                      added: entries.newCount,
                      existing: entries.existingCount,
                    ),
                    const Divider(height: 24),
                    _SummaryRow(
                      icon: Icons.photo_library_outlined,
                      label: 'Fotos',
                      added: plan.newImageCount,
                      existing: plan.existingImageCount,
                    ),
                    const SizedBox(height: 20),
                    if (conflicts > 0)
                      StatusBanner(
                        title: conflicts == 1
                            ? '1 abweichendes Foto'
                            : '$conflicts abweichende Fotos',
                        message:
                            'Die vorhandenen Fotos bleiben erhalten. Abweichende Bilder aus dem ZIP werden übersprungen.',
                        icon: Icons.difference_outlined,
                      ),
                    if (entries.conflictCount > 0)
                      Text(
                        '${entries.conflictCount} Einträge weichen bei gleichem Datum und Kilometerstand ab. Sie werden separat ergänzt.',
                      ),
                    if (entries.incompleteCount > 0)
                      Text(
                        '${entries.incompleteCount} unvollständig, ohne Statistik.',
                      ),
                    const SizedBox(height: 8),
                    Text(
                      canRestore
                          ? 'Die App ergänzt nur fehlende Einträge und Fotos. Alles Vorhandene bleibt erhalten.'
                          : 'Dein Fahrtenbuch bleibt unverändert.',
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
            if (canRestore)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  entries.newCount == 0
                      ? 'Fotos ergänzen'
                      : 'Backup einspielen',
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(canRestore ? 'Abbrechen' : 'Schließen'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.added,
    required this.existing,
  });
  final IconData icon;
  final String label;
  final int added;
  final int existing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, color: theme.colorScheme.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.titleMedium),
              Text(
                '$existing vorhanden',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Text(
          '+$added',
          style: theme.textTheme.headlineSmall?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ],
    );
  }
}
