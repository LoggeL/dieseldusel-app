import 'package:flutter/material.dart';

import '../models/import_plan.dart';
import '../services/import_service.dart';
import '../theme/app_theme.dart';
import 'app_ui.dart';

/// No writes happen while reviewing the file. Dismissing this sheet is cancel.
class ImportPreview extends StatelessWidget {
  const ImportPreview({
    super.key,
    required this.filename,
    required this.parsed,
    required this.plan,
  });

  final String filename;
  final ImportParseResult parsed;
  final ImportPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canImport = plan.newCount > 0;
    final rejected = parsed.rejectedRows;
    final total = parsed.logs.length + parsed.skippedRows;
    final zeros = parsed.logs.where((log) => !log.isValid).length;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.page,
          AppSpacing.xs,
          AppSpacing.page,
          AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Import prüfen', style: theme.textTheme.headlineSmall),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      filename,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AppSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.xs,
                      ),
                      child: Column(
                        children: [
                          AppDataRow(label: 'In der Datei', value: '$total'),
                          AppDataRow(
                            label: 'Schon vorhanden',
                            value: '${plan.existingCount}',
                          ),
                          if (parsed.skippedRows > 0)
                            AppDataRow(
                              label: 'Ungültig',
                              value: '${parsed.skippedRows}',
                            ),
                          const Divider(),
                          AppDataRow(
                            icon: Icons.add_circle_outline_rounded,
                            label: 'Neu',
                            value: '${plan.newCount}',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      canImport
                          ? 'Vorhandene Einträge und Fotos bleiben unverändert.'
                          : parsed.logs.isEmpty
                          ? 'Keine lesbaren Einträge gefunden.'
                          : 'Alle lesbaren Einträge sind schon vorhanden.',
                      style: theme.textTheme.titleSmall,
                    ),
                    if (canImport && zeros > 0)
                      _Hint(
                        zeros == 1
                            ? 'Eine Zeile enthält Nullwerte. Diese bleiben erhalten.'
                            : '$zeros Zeilen enthalten Nullwerte. Diese bleiben erhalten.',
                      ),
                    if (plan.incompleteCount > 0)
                      _Hint(
                        plan.incompleteCount == 1
                            ? 'Ein unvollständiger Tankstopp erscheint nur im Fahrtenbuch und zählt bei der Auswertung nicht mit.'
                            : '${plan.incompleteCount} unvollständige Tankstopps bleiben von der Auswertung ausgenommen.',
                      ),
                    if (plan.duplicateCount > 0)
                      _Hint(
                        plan.duplicateCount == 1
                            ? 'Eine Zeile kommt doppelt vor. Beide Exemplare bleiben erhalten.'
                            : 'Die Datei enthält ${plan.duplicateCount} Wiederholungen. Die Anzahl bleibt erhalten.',
                      ),
                    if (plan.conflictCount > 0)
                      _Hint(
                        plan.conflictCount == 1
                            ? 'Bei einem Eintrag stimmen Datum und Kilometerstand mit einem anderen überein. Die übrigen Angaben weichen ab. Beide bleiben separat.'
                            : 'Bei ${plan.conflictCount} Einträgen stimmen Datum und Kilometerstand mit anderen überein. Abweichende Einträge bleiben separat.',
                      ),
                    if (rejected.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        'Diese Zeilen werden übersprungen',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                      for (final row in rejected.take(5))
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.xs),
                          child: Text(
                            'Zeile ${row.rowNumber} · ${row.reasons.join(' ')}',
                          ),
                        ),
                      if (rejected.length > 5)
                        Text('und ${rejected.length - 5} weitere'),
                    ],
                    const SizedBox(height: AppSpacing.md),
                  ],
                ),
              ),
            ),
            if (canImport)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  plan.newCount == 1
                      ? '1 Eintrag ergänzen'
                      : '${plan.newCount} Einträge ergänzen',
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(canImport ? 'Abbrechen' : 'Schließen'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            color: theme.colorScheme.secondary,
            size: 19,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(message, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
