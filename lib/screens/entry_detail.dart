import 'package:flutter/material.dart';

import '../models/fuel_log.dart';
import '../models/scan_photo.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/photo_viewer.dart';
import 'manual_entry.dart';

class EntryDetailScreen extends StatelessWidget {
  const EntryDetailScreen({
    super.key,
    required this.log,
    required this.photos,
    this.photoError = false,
    this.repository,
  });

  final FuelLog log;
  final List<ScanPhoto> photos;
  final bool photoError;
  final FuelLogRepository? repository;

  Future<void> _edit(BuildContext context) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManualEntryScreen(existingLog: log, repository: repository),
      ),
    );
    if (saved == true && context.mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final consumption = log.consumptionCalculated;
    final computer = log.consumptionBordcomputer;
    return Scaffold(
      appBar: AppBar(
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('Tankstopp')),
        actions: [
          if (log.id != null)
            IconButton.filledTonal(
              tooltip: 'Bearbeiten',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _edit(context),
            ),
          const SizedBox(width: AppSpacing.md),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.md,
                AppSpacing.page,
                AppSpacing.xxl,
              ),
              children: [
                Text(
                  formatAppDate(log.date),
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      log.costs > 0
                          ? '${formatMetric(log.costs, 2)} €'
                          : 'Kosten fehlen',
                      style: theme.textTheme.displayMedium?.copyWith(
                        color: log.costs > 0
                            ? theme.colorScheme.onSurface
                            : theme.colorScheme.secondary,
                      ),
                    ),
                  ),
                ),
                if (log.note.trim().isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  SelectableText(log.note, style: theme.textTheme.bodyLarge),
                ],
                if (photos.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  _PhotoStrip(photos: photos),
                ] else if (photoError) ...[
                  const SizedBox(height: AppSpacing.lg),
                  const StatusBanner(
                    title: 'Fotos nicht verfügbar',
                    message: 'Das Fotoverzeichnis ist gerade nicht lesbar.',
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                if (!log.isValidForStatistics) ...[
                  const StatusBanner(
                    title: 'Ohne Statistik',
                    message:
                        'Ergänze die fehlenden Angaben, damit die Fahrt in die Auswertung einfließt.',
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                AppSurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SectionHeader(title: 'Tankfüllung'),
                      const SizedBox(height: AppSpacing.xs),
                      AppDataRow(
                        label: 'Menge',
                        value: log.liters > 0
                            ? '${formatLiters(log.liters)} L'
                            : 'Menge fehlt',
                      ),
                      AppDataRow(
                        label: 'Literpreis',
                        value: log.euroPerLiter > 0
                            ? '${formatMetric(log.euroPerLiter, 3)} €/L'
                            : 'Literpreis fehlt',
                      ),
                      const Divider(height: AppSpacing.xl),
                      const SectionHeader(title: 'Fahrt'),
                      const SizedBox(height: AppSpacing.xs),
                      AppDataRow(
                        label: 'Kilometerstand',
                        value: log.totalKm > 0
                            ? '${formatMetric(log.totalKm, 0)} km'
                            : 'Fehlt',
                      ),
                      AppDataRow(
                        label: 'Strecke',
                        value: log.tripKm > 0
                            ? '${formatMetric(log.tripKm, 1)} km'
                            : 'Fehlt',
                      ),
                      if (consumption != null)
                        AppDataRow(
                          label: 'Verbrauch',
                          value: '${formatMetric(consumption, 2)} L/100 km',
                          valueColor: theme.colorScheme.primary,
                        ),
                      if (computer != null && computer > 0)
                        AppDataRow(
                          label: 'Bordcomputer',
                          value: '${formatMetric(computer, 1)} L/100 km',
                          valueColor: theme.colorScheme.secondary,
                        ),
                      if (log.costs > 0 && log.tripKm > 0)
                        AppDataRow(
                          label: 'Kosten je 100 km',
                          value:
                              '${formatMetric(log.costs / log.tripKm * 100, 2)} €',
                        ),
                    ],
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

class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.photos});

  final List<ScanPhoto> photos;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = photos.length;
        final columns = count == 1 || constraints.maxWidth < 280 ? 1 : 2;
        final width =
            (constraints.maxWidth - (columns - 1) * AppSpacing.sm) / columns;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final (index, photo) in photos.indexed)
              SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: (width * (columns == 1 ? 0.62 : 1.15)).clamp(
                        148.0,
                        280.0,
                      ),
                      child: PhotoThumbnail(
                        photo: photo,
                        onTap: () => showPhotoViewer(
                          context,
                          photos,
                          initialIndex: index,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(photo.kind.label, style: theme.textTheme.labelLarge),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
